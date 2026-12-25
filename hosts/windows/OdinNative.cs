// Native AOT compatible P/Invoke bindings for `pi_odin.dll` (`odin/abi/pi_odin.h`, ABI v1).
// All struct layouts and callback calling conventions match `pi_odin.h` exactly on Windows x64/ARM64.
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace Pi;

static unsafe partial class OdinNative
{
	public const uint AbiVersion = 1u;

	/// <summary>
	/// WinUI 3 `Microsoft.UI.Xaml.Media.DxInterop.ISwapChainPanelNative` IID, verified directly
	/// against Microsoft.WindowsAppSDK.WinUI 2.7.0 `microsoft.ui.xaml.media.dxinterop.h`.
	/// </summary>
	public static readonly Guid SwapChainPanelNativeIid = new("63AAD0B8-7C24-40FF-85A8-640D944CC325");

	[StructLayout(LayoutKind.Sequential)]
	public struct PiOdinStr
	{
		public byte* Ptr;
		public nuint Len;
	}

	[StructLayout(LayoutKind.Sequential)]
	public struct PiOdinRect
	{
		public float X;
		public float Y;
		public float W;
		public float H;
	}

	public enum SurfaceKind : int
	{
		MetalLayer = 1,
		SwapChainPanel = 2,
	}

	public enum HitKind : int
	{
		None = 0,
		Drag = 1,
		Control = 2,
		Text = 3,
	}

	public enum CursorKind : int
	{
		Default = 0,
		Pointer = 1,
		IBeam = 2,
		ResizeEW = 3,
		ResizeNS = 4,
	}

	[StructLayout(LayoutKind.Sequential)]
	public struct SurfaceDesc
	{
		public uint StructSize;
		public SurfaceKind Kind;
		public nint NativeHandle;
		public float Width;
		public float Height;
		public float Scale;
	}

	/// <summary>
	/// Mirrors `struct pi_odin_host` (`112` bytes on 64-bit). Unmanaged function pointers use `byte`
	/// for C `_Bool` parameters to stay 100% blittable and Native AOT clean.
	/// </summary>
	[StructLayout(LayoutKind.Sequential)]
	public struct PiOdinHost
	{
		public uint StructSize;
		public nint UserData;
		public delegate* unmanaged[Cdecl]<nint, nint, void> RequestFrame;
		public delegate* unmanaged[Cdecl]<nint, nint, byte*, nuint, byte, void> TransportSend;
		public delegate* unmanaged[Cdecl]<nint, nint, PiOdinStr, void> PageSend;
		public delegate* unmanaged[Cdecl]<nint, nint, PiOdinRect*, nuint, void> TitlebarControls;
		public delegate* unmanaged[Cdecl]<nint, nint, int, void> SetCursor;
		public delegate* unmanaged[Cdecl]<nint, nint, PiOdinRect, void> ImeCaret;
		public delegate* unmanaged[Cdecl]<nint, PiOdinStr, void> ClipboardSet;
		public delegate* unmanaged[Cdecl]<nint, byte*, nuint, nuint> ClipboardGet;
		public delegate* unmanaged[Cdecl]<nint, PiOdinStr, void> OpenExternal;
		public delegate* unmanaged[Cdecl]<nint, nint, void> A11yChanged;
		public delegate* unmanaged[Cdecl]<nint, int, PiOdinStr, void> Log;
		public delegate* unmanaged[Cdecl]<nint, nint, void> ImeCancel;
	}

	[StructLayout(LayoutKind.Sequential)]
	public struct PiOdinPointer
	{
		public uint StructSize;
		public int Phase;       // 0=move, 1=down, 2=up, 3=cancel, 4=wheel
		public int Button;      // 0=none, 1=primary, 2=secondary, 3=middle, 4=back, 5=forward
		public int PointerType; // 0=mouse, 1=touch, 2=pen, 3=trackpad_wheel
		public float X;
		public float Y;
		public float Dx;
		public float Dy;
		public float Pressure;
		public uint Modifiers;  // bit0=shift, bit1=ctrl, bit2=alt, bit3=meta
		public uint ClickCount;
		public double TimestampSec;
	}

	[StructLayout(LayoutKind.Sequential)]
	public struct PiOdinKey
	{
		public uint StructSize;
		public int Phase; // 1=down, 2=up
		public uint KeyCode;
		public uint ScanCode;
		public uint Modifiers;
		public byte IsRepeat;
	}

	public static bool VerifyStructSizes() =>
		sizeof(PiOdinStr) == 16 &&
		sizeof(PiOdinRect) == 16 &&
		sizeof(SurfaceDesc) == 32 &&
		sizeof(PiOdinHost) == 112 &&
		sizeof(PiOdinPointer) == 56 &&
		sizeof(PiOdinKey) == 24;

	public static bool TryProbeLibrary(out string? reason)
	{
		if (!VerifyStructSizes())
		{
			reason = "C ABI struct layout size mismatch";
			return false;
		}
		string candidatePath = Path.Combine(AppContext.BaseDirectory, "pi_odin.dll");
		// Use absolute path + `SafeDirectories` (ApplicationDirectory | System32 | UserDirectories) so
		// Windows resolves `pi_odin.dll`'s System32 DX12/Win32 imports under Native AOT (`PublishAot=true`).
		if (!NativeLibrary.TryLoad(candidatePath, out var handle) &&
			!NativeLibrary.TryLoad("pi_odin", typeof(OdinNative).Assembly, DllImportSearchPath.SafeDirectories, out handle))
		{
			reason = $"pi_odin.dll could not be loaded from {candidatePath}";
			return false;
		}
		try
		{
			uint version = pi_odin_abi_version();
			if (version != AbiVersion)
			{
				reason = $"pi_odin.dll ABI version mismatch: expected {AbiVersion}, got {version}";
				return false;
			}
			reason = null;
			return true;
		}
		catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException or BadImageFormatException)
		{
			reason = ex.Message;
			return false;
		}
		finally
		{
			NativeLibrary.Free(handle);
		}
	}

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial uint pi_odin_abi_version();

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial nint pi_odin_engine_create(in PiOdinHost host);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_engine_destroy(nint engine);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial nint pi_odin_view_create(nint engine, in SurfaceDesc desc);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_destroy(nint view);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_resize(nint view, float width, float height, float scale);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_set_active(nint view, [MarshalAs(UnmanagedType.I1)] bool active);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_set_live_resize(nint view, [MarshalAs(UnmanagedType.I1)] bool inLiveResize);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	[return: MarshalAs(UnmanagedType.I1)]
	public static partial bool pi_odin_view_frame(nint view, double nowSeconds);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_page_message(nint view, PiOdinStr json);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_transport_open(nint view);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_transport_recv(
		nint view, byte* bytes, nuint len, [MarshalAs(UnmanagedType.I1)] bool isText);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_transport_closed(nint view, int closeCode);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	[return: MarshalAs(UnmanagedType.I1)]
	public static partial bool pi_odin_view_pointer(nint view, in PiOdinPointer ev);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	[return: MarshalAs(UnmanagedType.I1)]
	public static partial bool pi_odin_view_key(nint view, in PiOdinKey ev);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_text(nint view, PiOdinStr utf8);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_ime_compose(nint view, PiOdinStr markedUtf8, int selStart, int selLen);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_ime_commit(nint view, PiOdinStr committedUtf8);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_focus(nint view, [MarshalAs(UnmanagedType.I1)] bool focused);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial HitKind pi_odin_view_hit_test(nint view, float x, float y);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial nuint pi_odin_view_a11y_snapshot(nint view, byte* buf, nuint cap);

	[LibraryImport("pi_odin")]
	[UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
	public static partial void pi_odin_view_a11y_action(nint view, ulong nodeId, int action);
}
