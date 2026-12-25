// Per-window C ABI v1 bridge between WinUI 3 (`OdinLayer`) and `pi_odin.dll`.
// Manages a process-wide shared `pi_odin_engine`, acquires WinUI 3 `ISwapChainPanelNative` on the
// UI thread (`63AAD0B8-7C24-40FF-85A8-640D944CC325`), and dispatches all 11 `[UnmanagedCallersOnly]`
// callbacks safely without ever re-entering Odin synchronously from inside a callback.
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;
using WinRT;
using DispatcherQueue = Microsoft.UI.Dispatching.DispatcherQueue;

namespace Pi;

interface IOdinHostSink
{
	DispatcherQueue Dispatcher { get; }
	void OnRequestFrame();
	void OnTransportSend(byte[] payload, bool isText);
	void OnPageSend(string json);
	void OnTitlebarControls(OdinCssRect[] rects);
	void OnSetCursor(OdinNative.CursorKind cursor);
	void OnImeCaret(OdinCssRect caret);
	void OnImeCancelRequested();
	void OnImeCancelAborted();
	void OnImeCancel();
	void OnA11yChanged();
}

sealed partial class OdinBridge : IDisposable
{
	const uint CF_UNICODETEXT = 13u;

	static readonly object EngineGate = new();
	static nint SharedEngine;
	static int EngineRefCount;
	static readonly ConcurrentDictionary<nint, WeakReference<OdinBridge>> ViewMap = new();

	// Cached UTF-8 clipboard text synchronized on the UI thread for synchronous `clipboard_get` queries.
	static readonly object ClipboardGate = new();
	static byte[] CachedClipboardUtf8 = [];

	readonly IOdinHostSink sink;
	nint engine;
	nint view;
	nint swapChainPanelNative;
	bool disposed;

	OdinBridge(IOdinHostSink sink)
	{
		this.sink = sink;
	}

	public bool IsReady => !disposed && view != 0;

	public static OdinBridge? TryCreate(
		IOdinHostSink sink,
		SwapChainPanel panel,
		float cssWidth,
		float cssHeight,
		float scale,
		out string? error)
	{
		if (!OdinNative.TryProbeLibrary(out error)) return null;

		nint panelNative = QuerySwapChainPanelNative(panel);
		if (panelNative == 0)
		{
			error = $"QueryInterface({OdinNative.SwapChainPanelNativeIid:B}) failed on SwapChainPanel";
			return null;
		}

		var bridge = new OdinBridge(sink) { swapChainPanelNative = panelNative };
		nint eng = AcquireSharedEngine();
		if (eng == 0)
		{
			Marshal.Release(panelNative);
			bridge.swapChainPanelNative = 0;
			error = "pi_odin_engine_create returned null";
			return null;
		}
		bridge.engine = eng;

		unsafe
		{
			var desc = new OdinNative.SurfaceDesc
			{
				StructSize = (uint)sizeof(OdinNative.SurfaceDesc),
				Kind = OdinNative.SurfaceKind.SwapChainPanel,
				NativeHandle = panelNative,
				Width = Math.Max(1f, cssWidth),
				Height = Math.Max(1f, cssHeight),
				Scale = scale > 0f ? scale : 1f,
			};

			nint createdView = OdinNative.pi_odin_view_create(eng, in desc);
			if (createdView == 0)
			{
				bridge.Dispose();
				error = "pi_odin_view_create returned null";
				return null;
			}
			bridge.view = createdView;
		}
		ViewMap[bridge.view] = new WeakReference<OdinBridge>(bridge);
		RefreshClipboardCacheAsync();
		error = null;
		return bridge;
	}

	public void Resize(float cssWidth, float cssHeight, float scale)
	{
		if (!IsReady) return;
		OdinNative.pi_odin_view_resize(view, Math.Max(0f, cssWidth), Math.Max(0f, cssHeight), scale > 0f ? scale : 1f);
	}

	public void SetActive(bool active)
	{
		if (!IsReady) return;
		OdinNative.pi_odin_view_set_active(view, active);
	}

	public void SetLiveResize(bool inLiveResize)
	{
		if (!IsReady) return;
		OdinNative.pi_odin_view_set_live_resize(view, inLiveResize);
	}

	public bool RenderFrame(double nowSeconds) =>
		IsReady && OdinNative.pi_odin_view_frame(view, nowSeconds);

	public unsafe void SendPageMessage(string json)
	{
		if (!IsReady || string.IsNullOrEmpty(json)) return;
		byte[] bytes = Encoding.UTF8.GetBytes(json);
		fixed (byte* ptr = bytes)
		{
			OdinNative.pi_odin_view_page_message(view, new OdinNative.PiOdinStr { Ptr = ptr, Len = (nuint)bytes.Length });
		}
	}

	public void NotifyTransportOpen()
	{
		if (!IsReady) return;
		OdinNative.pi_odin_view_transport_open(view);
	}

	public unsafe void NotifyTransportRecv(ReadOnlySpan<byte> payload, bool isText)
	{
		if (!IsReady) return;
		fixed (byte* ptr = payload)
		{
			OdinNative.pi_odin_view_transport_recv(view, ptr, (nuint)payload.Length, isText);
		}
	}

	public void NotifyTransportClosed(int closeCode)
	{
		if (!IsReady) return;
		OdinNative.pi_odin_view_transport_closed(view, closeCode);
	}

	public bool DispatchPointer(in OdinNative.PiOdinPointer ev) =>
		IsReady && OdinNative.pi_odin_view_pointer(view, in ev);

	public bool DispatchKey(in OdinNative.PiOdinKey ev) =>
		IsReady && OdinNative.pi_odin_view_key(view, in ev);

	public unsafe void DispatchText(string text)
	{
		if (!IsReady || string.IsNullOrEmpty(text)) return;
		byte[] bytes = Encoding.UTF8.GetBytes(text);
		fixed (byte* ptr = bytes)
		{
			OdinNative.pi_odin_view_text(view, new OdinNative.PiOdinStr { Ptr = ptr, Len = (nuint)bytes.Length });
		}
	}

	public unsafe void DispatchImeCompose(string marked, int selStart, int selLen)
	{
		if (!IsReady) return;
		byte[] bytes = string.IsNullOrEmpty(marked) ? [] : Encoding.UTF8.GetBytes(marked);
		fixed (byte* ptr = bytes)
		{
			OdinNative.pi_odin_view_ime_compose(
				view,
				new OdinNative.PiOdinStr { Ptr = bytes.Length > 0 ? ptr : null, Len = (nuint)bytes.Length },
				selStart,
				selLen);
		}
	}

	public unsafe void DispatchImeCommit(string committed)
	{
		if (!IsReady) return;
		byte[] bytes = string.IsNullOrEmpty(committed) ? [] : Encoding.UTF8.GetBytes(committed);
		fixed (byte* ptr = bytes)
		{
			OdinNative.pi_odin_view_ime_commit(
				view,
				new OdinNative.PiOdinStr { Ptr = bytes.Length > 0 ? ptr : null, Len = (nuint)bytes.Length });
		}
	}

	public void SetFocus(bool focused, nint hwnd = 0)
	{
		if (!IsReady) return;
		if (focused) RefreshClipboardCacheSync(hwnd);
		OdinNative.pi_odin_view_focus(view, focused);
	}

	public OdinNative.HitKind HitTest(float x, float y) =>
		IsReady ? OdinNative.pi_odin_view_hit_test(view, x, y) : OdinNative.HitKind.None;

	public unsafe List<OdinA11yNode> ReadA11ySnapshot()
	{
		if (!IsReady) return [];
		nuint needed = OdinNative.pi_odin_view_a11y_snapshot(view, null, 0);
		if (needed == 0 || needed > 4 * 1024 * 1024) return [];
		byte[] buf = new byte[(int)needed];
		fixed (byte* ptr = buf)
		{
			nuint written = OdinNative.pi_odin_view_a11y_snapshot(view, ptr, needed);
			int len = (int)Math.Min(written, (nuint)buf.Length);
			return OdinControlPlane.ParseA11ySnapshot(buf.AsSpan(0, len));
		}
	}

	public void PerformA11yAction(ulong nodeId, int action)
	{
		if (!IsReady) return;
		OdinNative.pi_odin_view_a11y_action(view, nodeId, action);
	}

	public void Dispose()
	{
		if (disposed) return;
		disposed = true;

		if (view != 0)
		{
			ViewMap.TryRemove(view, out _);
			OdinNative.pi_odin_view_set_active(view, false);
			OdinNative.pi_odin_view_destroy(view);
			view = 0;
		}
		if (engine != 0)
		{
			ReleaseSharedEngine();
			engine = 0;
		}
		if (swapChainPanelNative != 0)
		{
			Marshal.Release(swapChainPanelNative);
			swapChainPanelNative = 0;
		}
	}

	static nint QuerySwapChainPanelNative(SwapChainPanel panel)
	{
		nint inspectable = MarshalInspectable<SwapChainPanel>.FromManaged(panel);
		if (inspectable == 0) return 0;
		try
		{
			var iid = OdinNative.SwapChainPanelNativeIid;
			int hr = Marshal.QueryInterface(inspectable, in iid, out nint nativePtr);
			return hr == 0 ? nativePtr : 0;
		}
		finally
		{
			Marshal.Release(inspectable);
		}
	}

	static unsafe nint AcquireSharedEngine()
	{
		lock (EngineGate)
		{
			if (SharedEngine != 0)
			{
				EngineRefCount++;
				return SharedEngine;
			}
			var host = new OdinNative.PiOdinHost
			{
				StructSize = (uint)sizeof(OdinNative.PiOdinHost),
				UserData = 0,
				RequestFrame = &OnRequestFrameNative,
				TransportSend = &OnTransportSendNative,
				PageSend = &OnPageSendNative,
				TitlebarControls = &OnTitlebarControlsNative,
				SetCursor = &OnSetCursorNative,
				ImeCaret = &OnImeCaretNative,
				ClipboardSet = &OnClipboardSetNative,
				ClipboardGet = &OnClipboardGetNative,
				OpenExternal = &OnOpenExternalNative,
				A11yChanged = &OnA11yChangedNative,
				Log = &OnLogNative,
				ImeCancel = &OnImeCancelNative,
			};
			nint created = OdinNative.pi_odin_engine_create(in host);
			if (created != 0)
			{
				SharedEngine = created;
				EngineRefCount = 1;
			}
			return created;
		}
	}

	static void ReleaseSharedEngine()
	{
		lock (EngineGate)
		{
			if (SharedEngine == 0) return;
			EngineRefCount--;
			if (EngineRefCount <= 0)
			{
				OdinNative.pi_odin_engine_destroy(SharedEngine);
				SharedEngine = 0;
				EngineRefCount = 0;
			}
		}
	}

	static OdinBridge? Lookup(nint viewHandle) =>
		ViewMap.TryGetValue(viewHandle, out var weak) && weak.TryGetTarget(out var target) && !target.disposed
			? target
			: null;

	static unsafe string ReadUtf8(OdinNative.PiOdinStr s) =>
		s.Ptr == null || s.Len == 0 ? "" : Encoding.UTF8.GetString(s.Ptr, checked((int)s.Len));

	/// <summary>
	/// Synchronously refreshes the UTF-8 clipboard cache via Win32 `CF_UNICODETEXT` so `clipboard_get`
	/// returns up-to-date text immediately on window activation and right before `Ctrl+V` / paste.
	/// Falls back to async WinRT `Clipboard.GetContent()` only if another process transiently holds
	/// the Win32 clipboard lock.
	/// </summary>
	public static unsafe void RefreshClipboardCacheSync(nint hwnd = 0)
	{
		if (!OpenClipboard(hwnd))
		{
			RefreshClipboardCacheAsync();
			return;
		}
		try
		{
			if (!IsClipboardFormatAvailable(CF_UNICODETEXT))
			{
				lock (ClipboardGate) CachedClipboardUtf8 = [];
				return;
			}
			nint handle = GetClipboardData(CF_UNICODETEXT);
			if (handle == 0)
			{
				lock (ClipboardGate) CachedClipboardUtf8 = [];
				return;
			}
			char* locked = (char*)GlobalLock(handle);
			if (locked == null) return;
			try
			{
				string text = new(locked);
				byte[] utf8 = Encoding.UTF8.GetBytes(text);
				lock (ClipboardGate) CachedClipboardUtf8 = utf8;
			}
			finally
			{
				GlobalUnlock(handle);
			}
		}
		finally
		{
			CloseClipboard();
		}
	}

	static async void RefreshClipboardCacheAsync()
	{
		try
		{
			var content = Clipboard.GetContent();
			if (content is not null && content.Contains(StandardDataFormats.Text))
			{
				string text = await content.GetTextAsync();
				byte[] utf8 = Encoding.UTF8.GetBytes(text);
				lock (ClipboardGate) CachedClipboardUtf8 = utf8;
			}
		}
		catch
		{
			// Clipboard may be locked transiently by another process.
		}
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnRequestFrameNative(nint _userData, nint viewHandle)
	{
		if (Lookup(viewHandle) is not { } bridge) return;
		// Schedule via dispatcher so callback never re-enters Odin synchronously.
		bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (!bridge.disposed) bridge.sink.OnRequestFrame();
		});
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static unsafe void OnTransportSendNative(nint _userData, nint viewHandle, byte* bytes, nuint len, byte isText)
	{
		if (Lookup(viewHandle) is not { } bridge || bytes == null || len == 0 || len > 1024 * 1024) return;
		byte[] copy = new byte[(int)len];
		new ReadOnlySpan<byte>(bytes, copy.Length).CopyTo(copy);
		bool text = isText != 0;
		bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (!bridge.disposed) bridge.sink.OnTransportSend(copy, text);
		});
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnPageSendNative(nint _userData, nint viewHandle, OdinNative.PiOdinStr json)
	{
		if (Lookup(viewHandle) is not { } bridge) return;
		string text = ReadUtf8(json);
		if (text.Length == 0) return;
		bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (!bridge.disposed) bridge.sink.OnPageSend(text);
		});
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static unsafe void OnTitlebarControlsNative(nint _userData, nint viewHandle, OdinNative.PiOdinRect* rects, nuint count)
	{
		if (Lookup(viewHandle) is not { } bridge) return;
		int n = count > 256 ? 256 : (int)count;
		var copy = n > 0 && rects != null ? new OdinCssRect[n] : [];
		for (int i = 0; i < copy.Length; i++)
			copy[i] = new OdinCssRect(rects[i].X, rects[i].Y, rects[i].W, rects[i].H);
		bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (!bridge.disposed) bridge.sink.OnTitlebarControls(copy);
		});
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnSetCursorNative(nint _userData, nint viewHandle, int cursor)
	{
		if (Lookup(viewHandle) is not { } bridge) return;
		var kind = Enum.IsDefined(typeof(OdinNative.CursorKind), cursor)
			? (OdinNative.CursorKind)cursor
			: OdinNative.CursorKind.Default;
		bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (!bridge.disposed) bridge.sink.OnSetCursor(kind);
		});
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnImeCaretNative(nint _userData, nint viewHandle, OdinNative.PiOdinRect caret)
	{
		if (Lookup(viewHandle) is not { } bridge) return;
		var rect = new OdinCssRect(caret.X, caret.Y, caret.W, caret.H);
		bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (!bridge.disposed) bridge.sink.OnImeCaret(rect);
		});
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnClipboardSetNative(nint _userData, OdinNative.PiOdinStr text)
	{
		string value = ReadUtf8(text);
		byte[] utf8 = Encoding.UTF8.GetBytes(value);
		lock (ClipboardGate) CachedClipboardUtf8 = utf8;
		try
		{
			var package = new DataPackage();
			package.SetText(value);
			Clipboard.SetContent(package);
		}
		catch
		{
			// Ignore transient WinRT clipboard contention.
		}
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static unsafe nuint OnClipboardGetNative(nint _userData, byte* buf, nuint cap)
	{
		byte[] cached;
		lock (ClipboardGate) cached = CachedClipboardUtf8;
		if (buf != null && cap >= (nuint)cached.Length && cached.Length > 0)
			cached.AsSpan().CopyTo(new Span<byte>(buf, cached.Length));
		return (nuint)cached.Length;
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnOpenExternalNative(nint _userData, OdinNative.PiOdinStr url)
	{
		string raw = ReadUtf8(url);
		if (!Uri.TryCreate(raw, UriKind.Absolute, out var uri)) return;
		if (uri.Scheme is not ("http" or "https" or "mailto")) return;
		_ = Launcher.LaunchUriAsync(uri);
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnA11yChangedNative(nint _userData, nint viewHandle)
	{
		if (Lookup(viewHandle) is not { } bridge) return;
		bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (!bridge.disposed) bridge.sink.OnA11yChanged();
		});
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnLogNative(nint _userData, int level, OdinNative.PiOdinStr msg)
	{
		string tag = level switch { 0 => "DBG", 1 => "INF", 2 => "WRN", 3 => "ERR", _ => "LOG" };
		OdinLayer.LogDiag($"[native:{tag}] {ReadUtf8(msg)}");
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	static void OnImeCancelNative(nint _userData, nint viewHandle)
	{
		if (Lookup(viewHandle) is not { } bridge) return;
		bridge.sink.OnImeCancelRequested();
		if (!bridge.sink.Dispatcher.TryEnqueue(() =>
		{
			if (bridge.disposed)
			{
				bridge.sink.OnImeCancelAborted();
				return;
			}
			bridge.sink.OnImeCancel();
		}))
		{
			bridge.sink.OnImeCancelAborted();
		}
	}

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool OpenClipboard(nint hWndNewOwner);

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool CloseClipboard();

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool IsClipboardFormatAvailable(uint format);

	[LibraryImport("user32.dll")]
	private static partial nint GetClipboardData(uint uFormat);

	[LibraryImport("kernel32.dll")]
	private static partial nint GlobalLock(nint hMem);

	[LibraryImport("kernel32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool GlobalUnlock(nint hMem);
}
