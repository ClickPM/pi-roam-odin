// WinUI 3 Dual-Engine compositor & lifecycle coordinator (`OdinLayer`):
// - Inserts `OdinFocusHost` (`SwapChainPanel` + inverse DPI `ScaleTransform`) at `Root.Children.Insert(1, ...)`
//   with `Canvas.ZIndex = 1` (above `WebView2`, below `Cover` and `UpdateBar`, before `WebView2` in UIA).
// - Zero-conflict `CoreWebView2` bridge (`ch: "pi-odin"`), automatic rebind across `ReplacePage`.
// - Dedicated `WindowSubclass` (`Id = 2`) for foreground `VK_F5` anti-refresh hotkey (`HotKey = 2`),
//   live resize (`WM_ENTERSIZEMOVE` / `WM_EXITSIZEMOVE`), and Win32 `IMM32` CJK IME.
// - On-demand `CompositionTarget.Rendering` dirty-frame scheduling (0% GPU in Classic/idle/minimized).
// - Two-phase flicker-free toggle (`reveal` -> `painted` with 500ms safety timeout) + `MicaBackdrop`/
//   `DesktopAcrylicBackdrop` switching + `InputNonClientPointerSource` `Passthrough` & `Caption` regions.
using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Pi.Core;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using Windows.UI.Core;
using DispatcherQueue = Microsoft.UI.Dispatching.DispatcherQueue;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;
using WindowActivatedEventArgs = Microsoft.UI.Xaml.WindowActivatedEventArgs;

namespace Pi;

sealed partial class OdinLayer : IOdinHostSink
{
	const nuint SubclassId = 2; // Upstream `WindowSubclass.cs` uses Id = 1.
	const int F5HotKeyId = 2;   // Upstream `FullScreenKey.cs` uses HotKey = 1 (`VK_F11`).
	const uint WM_HOTKEY = 0x0312;
	const uint WM_ENTERSIZEMOVE = 0x0231;
	const uint WM_EXITSIZEMOVE = 0x0232;
	const uint VK_F5 = 0x74;
	const uint MOD_NOREPEAT = 0x4000;
	const int SM_CXDOUBLECLK = 36;
	const int SM_CYDOUBLECLK = 37;
	const string BootstrapScript = """
		(() => {
			const prev = window.__piOdinHost;
			if (!prev) {
				window.__piOdinHost = {
					platform: "windows",
					send(payload) {
						window.chrome.webview.postMessage({ ch: "pi-odin", ...payload });
					}
				};
			}
			window.dispatchEvent(new Event("pi-odin-ready"));
		})();
		""";

	readonly PiWindow window;
	readonly nint hwnd;
	readonly OdinFocusHost focusHost;
	readonly OdinTransport transport;
	readonly DispatcherQueueTimer wakeupTimer;
	readonly DispatcherQueueTimer revealTimeoutTimer;
	readonly Stopwatch clock = Stopwatch.StartNew();
	readonly OdinClickTracker clickTracker = new();
	readonly OdinWheelTracker wheelTracker = new();
	readonly OdinSurrogateAccumulator charAccumulator = new();
	readonly OdinImeCancelGate imeCancelGate = new();

	GCHandle subclassHandle;
	bool subclassInstalled;
	bool f5HotKeyRegistered;
	bool windowActive;
	bool windowMinimized;
	uint lastWindowDpi;
	bool suppressThemeSync;
	bool closed;

	OdinBridge? bridge;
	WebView2? observedWebView;
	CoreWebView2? attachedCore;
	int attachedCoreGen;
	TypedEventHandler<CoreWebView2, CoreWebView2WebMessageReceivedEventArgs>? webMessageHandler;
	TypedEventHandler<CoreWebView2, CoreWebView2NavigationStartingEventArgs>? navStartingHandler;
	long coverVisibilityToken;

	bool probeLive;
	bool remasteredRequested;
	bool remasteredShown;
	bool fallbackLocked;
	bool renderHooked;
	bool frameDirty;
	string activeBackdrop = "mica";
	bool? remasteredDarkOverride;
	OdinCssRect[] lastTitlebarControls = [];
	OdinCssRect lastImeCaret = new(320, 760, 2, 20);
	double lastFrameMs;
	double maxFrameMs;

	OdinLayer(PiWindow window)
	{
		this.window = window;
		hwnd = Win32Interop.GetWindowFromWindowId(window.AppWindow.Id);
		lastWindowDpi = GetWindowDpiSafe();
		windowMinimized = IsWindowMinimized();

		focusHost = new OdinFocusHost();
		Canvas.SetZIndex(focusHost, 1);
		focusHost.BindAccessibility(
			() => bridge?.ReadA11ySnapshot() ?? [],
			(id, act) => bridge?.PerformA11yAction(id, act),
			CssRectToScreen);

		focusHost.Panel.Loaded += (_, _) => OnGeometryChanged();
		focusHost.Panel.CompositionScaleChanged += (_, _) => OnGeometryChanged();
		focusHost.PointerMoved += OnPointerMoved;
		focusHost.PointerPressed += OnPointerPressed;
		focusHost.PointerReleased += OnPointerReleased;
		focusHost.PointerCanceled += OnPointerCanceled;
		focusHost.PointerExited += OnPointerExited;
		focusHost.PointerWheelChanged += OnPointerWheelChanged;
		focusHost.PreviewKeyDown += OnPreviewKeyDown;
		focusHost.PreviewKeyUp += OnPreviewKeyUp;
		focusHost.CharacterReceived += OnCharacterReceived;
		focusHost.GotFocus += (_, _) => bridge?.SetFocus(true, hwnd);
		focusHost.LostFocus += (_, _) =>
		{
			clickTracker.Reset();
			wheelTracker.Reset();
			charAccumulator.Reset();
			CancelImeCompositionSuppressed();
			bridge?.DispatchImeCompose("", 0, 0);
			bridge?.SetFocus(false, hwnd);
		};

		var toggleAccelerator = new KeyboardAccelerator { Key = VirtualKey.F5 };
		toggleAccelerator.Invoked += (_, args) =>
		{
			args.Handled = true;
			ToggleEngine();
		};
		focusHost.KeyboardAccelerators.Add(toggleAccelerator);

		transport = new OdinTransport(
			window.DispatcherQueue,
			() => bridge?.NotifyTransportOpen(),
			(bytes, isText) => bridge?.NotifyTransportRecv(bytes, isText),
			code => bridge?.NotifyTransportClosed(code),
			() => SendToPage(OdinControlPlane.BuildSimpleTypeJson("ticket")));

		wakeupTimer = window.DispatcherQueue.CreateTimer();
		wakeupTimer.IsRepeating = false;
		wakeupTimer.Tick += (_, _) => ScheduleFrame();

		revealTimeoutTimer = window.DispatcherQueue.CreateTimer();
		revealTimeoutTimer.IsRepeating = false;
		revealTimeoutTimer.Interval = TimeSpan.FromMilliseconds(500);
		revealTimeoutTimer.Tick += (_, _) => CompleteReturnToClassic();

		// Index 1 places Odin after KeyboardHold (0) and before Cover, UpdateBar, and dynamically added WebView2.
		window.RemasteredRoot.Children.Insert(1, focusHost);
		window.RemasteredRoot.SizeChanged += (_, _) => OnGeometryChanged();
		window.RemasteredRoot.ActualThemeChanged += OnRootActualThemeChanged;
		window.RemasteredRoot.LayoutUpdated += OnRootLayoutUpdated;
		coverVisibilityToken = window.RemasteredCover.RegisterPropertyChangedCallback(
			UIElement.VisibilityProperty, OnCoverVisibilityChanged);

		window.AppWindow.Changed += OnAppWindowChanged;
		window.Activated += OnWindowActivated;
		window.Closed += OnWindowClosed;

		InstallSubclass();
		AttachWebViewIfChanged();
	}

	public static OdinLayer Attach(PiWindow window) => new(window);

	public DispatcherQueue Dispatcher => window.DispatcherQueue;

	public double LastFrameMs => lastFrameMs;

	public double MaxFrameMs => maxFrameMs;

	public void ToggleEngine()
	{
		if (closed || fallbackLocked || !probeLive) return;
		if (window.ClassicState is not WindowState.Shown || window.RemasteredCover.Visibility == Visibility.Visible)
			return;
		remasteredRequested = !remasteredRequested;
		ApplyEngineTransition();
	}

	static readonly string? DebugLogPath = Environment.GetEnvironmentVariable("PI_ODIN_DEBUG_LOG");

	internal static void LogDiag(string line)
	{
		Trace.WriteLine($"[pi_odin] {line}");
		if (!string.IsNullOrEmpty(DebugLogPath))
		{
			try
			{
				File.AppendAllText(DebugLogPath, $"{DateTime.Now:HH:mm:ss.fff} {line}{Environment.NewLine}");
			}
			catch { }
		}
	}

	// -------------------------------------------------------------------------
	// IOdinHostSink callbacks (already marshalled onto UI DispatcherQueue)
	// -------------------------------------------------------------------------

	public void OnRequestFrame() => ScheduleFrame();

	public void OnTransportSend(byte[] payload, bool isText) => transport.Send(payload, isText);

	public void OnPageSend(string json)
	{
		if (closed) return;
		var cmd = OdinControlPlane.ParseOdinPageSend(json);
		switch (cmd.Kind)
		{
			case OdinPageCommandKind.Navigate when !string.IsNullOrEmpty(cmd.Text):
				SendToPage(OdinControlPlane.BuildNavigateJson(cmd.Text, cmd.Flag));
				break;
			case OdinPageCommandKind.Toggle:
				if (remasteredRequested) ToggleEngine();
				break;
			case OdinPageCommandKind.Fallback:
				LogDiag($"Engine requested fallback to Classic: {cmd.Text}");
				fallbackLocked = true;
				remasteredRequested = false;
				ApplyEngineTransition();
				break;
			case OdinPageCommandKind.Backdrop:
				activeBackdrop = OdinControlPlane.NormalizeBackdropMaterial(cmd.Text);
				if (remasteredShown) SyncRemasteredAppearance();
				break;
			case OdinPageCommandKind.Theme:
				remasteredDarkOverride = cmd.Flag;
				if (remasteredShown) SyncRemasteredAppearance();
				break;
			case OdinPageCommandKind.Wakeup:
				if (!windowMinimized)
				{
					wakeupTimer.Stop();
					wakeupTimer.Interval = TimeSpan.FromMilliseconds(cmd.Number);
					wakeupTimer.Start();
				}
				break;
		}
	}

	public void OnTitlebarControls(OdinCssRect[] rects)
	{
		lastTitlebarControls = rects;
		double textScale = window.CurrentTextScale;
		double barHeightCss = OdinControlPlane.ResolveTitlebarHeightCss(window.CurrentSafeAreas?.TitlebarArea.Height, textScale);
		SendToPage(OdinControlPlane.BuildMirrorJson(barHeightCss, rects));
		if (remasteredShown) ApplyNonClientRegions();
	}

	public void OnSetCursor(OdinNative.CursorKind cursor) => focusHost.SetCursor(cursor);

	public void OnImeCaret(OdinCssRect caret)
	{
		lastImeCaret = caret;
		double cssToPx = CssToPhysicalScale();
		OdinImeBridge.UpdateCaretPosition(
			hwnd,
			(int)Math.Round(caret.X * cssToPx),
			(int)Math.Round(caret.Y * cssToPx),
			(int)Math.Round(Math.Max(16f, caret.H) * cssToPx));
	}

	void CancelImeCompositionSuppressed()
	{
		if (imeCancelGate.IsCancelingNow) return;
		imeCancelGate.BeginSynchronousCancel();
		try
		{
			OdinImeBridge.CancelComposition(hwnd);
		}
		finally
		{
			imeCancelGate.EndSynchronousCancel();
		}
	}

	public void OnImeCancelRequested() => imeCancelGate.RequestAsyncCancel();

	public void OnImeCancelAborted() => imeCancelGate.AbandonAsyncCancel();

	public void OnImeCancel()
	{
		if (!imeCancelGate.BeginQueuedCancel()) return;
		try
		{
			if (!closed)
				OdinImeBridge.CancelComposition(hwnd);
		}
		finally
		{
			imeCancelGate.EndQueuedCancel();
		}
	}

	public void OnA11yChanged() => focusHost.NotifyA11yStructureChanged();

	// -------------------------------------------------------------------------
	// Dual-engine two-phase flicker-free transition & Cover precedence
	// -------------------------------------------------------------------------

	void EnsureBridgeCreated()
	{
		if (bridge is not null || closed || fallbackLocked) return;
		var (cssW, cssH, scale) = CurrentMetrics();
		bridge = OdinBridge.TryCreate(this, focusHost.Panel, cssW, cssH, scale, out string? error);
		if (bridge is null)
		{
			LogDiag($"Bridge unavailable, staying in Classic mode: {error}");
			fallbackLocked = true;
			return;
		}
		LogDiag($"Bridge created ok css={cssW}x{cssH} scale={scale}");
		SendHostContext();
		SyncSafeAreasToOdin();
	}

	void ApplyEngineTransition()
	{
		bool coverUp = window.RemasteredCover.Visibility == Visibility.Visible ||
			window.ClassicState is not WindowState.Shown;
		if (coverUp || !probeLive || fallbackLocked)
		{
			HideOdinImmediately(restoreWebView: !coverUp);
			return;
		}

		if (remasteredRequested)
		{
			EnsureBridgeCreated();
			if (bridge is null) return;

			revealTimeoutTimer.Stop();
			windowMinimized = IsWindowMinimized();

			// Make focusHost visible before measuring/syncing SwapChainPanel scale so `RasterScale()`
			// uses the live monitor scale (e.g. 1.75x) from Frame 1 instead of Collapsed's 1.0 default.
			focusHost.Visibility = Visibility.Visible;
			focusHost.IsHitTestVisible = true;
			OnGeometryChanged();
			if (!windowMinimized)
			{
				bridge.SetActive(true);
				RenderOneFrameNow();
			}

			remasteredShown = true;
			SendToPage(OdinControlPlane.BuildEngineJson(remastered: true));
			double barHeightCss = OdinControlPlane.ResolveTitlebarHeightCss(window.CurrentSafeAreas?.TitlebarArea.Height, window.CurrentTextScale);
			SendToPage(OdinControlPlane.BuildMirrorJson(barHeightCss, lastTitlebarControls));
			SyncRemasteredAppearance();

			if (window.ClassicWebView is { } web)
			{
				web.Visibility = Visibility.Collapsed;
				web.IsTabStop = false;
			}
			ApplyNonClientRegions();
			focusHost.Focus(FocusState.Programmatic);
			if (!windowMinimized) ScheduleFrame();
		}
		else if (remasteredShown)
		{
			// Phase 1 of flicker-free return: unhide Classic WebView and wait for 2-rAF `painted`.
			if (window.ClassicWebView is { } web)
			{
				web.Visibility = Visibility.Visible;
				web.IsTabStop = true;
			}
			ClearPassthroughRegions();
			SendToPage(OdinControlPlane.BuildEngineJson(remastered: false));
			SendToPage(OdinControlPlane.BuildSimpleTypeJson("reveal"));
			revealTimeoutTimer.Stop();
			revealTimeoutTimer.Start();
		}
		else
		{
			CompleteReturnToClassic();
		}
	}

	void CompleteReturnToClassic()
	{
		revealTimeoutTimer.Stop();
		if (remasteredRequested && probeLive && !fallbackLocked) return;
		HideOdinImmediately(restoreWebView: true);
	}

	void HideOdinImmediately(bool restoreWebView)
	{
		revealTimeoutTimer.Stop();
		wakeupTimer.Stop();
		clickTracker.Reset();
		wheelTracker.Reset();
		charAccumulator.Reset();
		CancelImeCompositionSuppressed();
		bridge?.DispatchImeCompose("", 0, 0);
		remasteredShown = false;
		UnhookRendering();
		bridge?.SetActive(false);
		ClearPassthroughRegions();
		focusHost.IsHitTestVisible = false;
		focusHost.Visibility = Visibility.Collapsed;
		RestoreClassicAppearanceSafe();
		if (restoreWebView && window.ClassicWebView is { } web)
		{
			web.Visibility = Visibility.Visible;
			web.IsTabStop = true;
			web.Focus(FocusState.Programmatic);
			window.RestoreClassicCaption();
		}
	}

	bool EffectiveRemasteredDark() => remasteredDarkOverride ?? window.IsRemasteredDark;

	void SyncRemasteredAppearance()
	{
		if (closed || !remasteredShown) return;
		bool prev = suppressThemeSync;
		suppressThemeSync = true;
		try
		{
			window.ApplyRemasteredAppearance(EffectiveRemasteredDark(), activeBackdrop);
		}
		finally
		{
			suppressThemeSync = prev;
		}
	}

	void RestoreClassicAppearanceSafe()
	{
		bool prev = suppressThemeSync;
		suppressThemeSync = true;
		try
		{
			window.RestoreClassicAppearance();
		}
		finally
		{
			suppressThemeSync = prev;
		}
	}

	void OnRootActualThemeChanged(FrameworkElement sender, object args)
	{
		if (closed) return;
		if (suppressThemeSync)
		{
			// Upstream `PiWindow.OnThemeChanged` runs before us and paints an opaque Root.Background;
			// re-assert Remastered transparent backdrop and caption glyphs without re-entering Odin.
			if (remasteredShown) SyncRemasteredAppearance();
			return;
		}
		if (remasteredShown) SyncRemasteredAppearance();
		SendHostContext();
	}

	// -------------------------------------------------------------------------
	// Non-client titlebar Passthrough + Caption region sync (P0 Spike #3)
	// -------------------------------------------------------------------------

	void ApplyNonClientRegions()
	{
		if (!remasteredShown) return;
		var source = InputNonClientPointerSource.GetForWindowId(window.AppWindow.Id);
		// `areas.TitlebarArea` is already in WinUI DIPs (not divided by TextScaleFactor), so convert with
		// pure `dipToPx = RasterScale()` while Odin CSS control rects convert with `cssToPx = dipToPx * textScale` (`W-03`).
		double dipToPx = RasterScale();
		double cssToPx = CssToPhysicalScale();
		RectInt32 titlebarPx = default;
		if (!window.IsFullScreen && window.CurrentSafeAreas is { } areas)
		{
			var bar = areas.TitlebarArea;
			int x = (int)Math.Ceiling(bar.X * dipToPx);
			int y = (int)Math.Ceiling(bar.Y * dipToPx);
			int r = (int)Math.Round(bar.Right * dipToPx);
			int b = (int)Math.Round(bar.Bottom * dipToPx);
			if (r > x && b > y) titlebarPx = new RectInt32(x, y, r - x, b - y);
		}

		var (passthrough, caption) = OdinControlPlane.ComputeTitlebarRegions(titlebarPx, lastTitlebarControls, cssToPx);
		if (passthrough.Length == 0)
			source.ClearRegionRects(NonClientRegionKind.Passthrough);
		else
			source.SetRegionRects(NonClientRegionKind.Passthrough, passthrough);

		if (caption.Length > 0)
			source.SetRegionRects(NonClientRegionKind.Caption, caption);
		else
			source.SetRegionRects(NonClientRegionKind.Caption, [new RectInt32(0, 0, 0, 0)]);
	}

	void ClearPassthroughRegions()
	{
		try
		{
			var source = InputNonClientPointerSource.GetForWindowId(window.AppWindow.Id);
			source.ClearRegionRects(NonClientRegionKind.Passthrough);
			// Match upstream `PiWindow.MarkCaption([])`: clearing Caption returns the entire titlebar to
			// WinUI system drag, which would swallow Classic titlebar button clicks after returning from Odin.
			source.SetRegionRects(NonClientRegionKind.Caption, [new RectInt32(0, 0, 0, 0)]);
		}
		catch { }
	}

	// -------------------------------------------------------------------------
	// On-demand dirty-frame rendering (0% GPU in Classic/idle, P0 Spike #8)
	// -------------------------------------------------------------------------

	void ScheduleFrame()
	{
		if (closed || !remasteredShown || bridge is null || windowMinimized || IsWindowMinimized()) return;
		frameDirty = true;
		if (!renderHooked)
		{
			CompositionTarget.Rendering += OnCompositionRendering;
			renderHooked = true;
		}
	}

	void UnhookRendering()
	{
		frameDirty = false;
		if (renderHooked)
		{
			CompositionTarget.Rendering -= OnCompositionRendering;
			renderHooked = false;
		}
	}

	void OnCompositionRendering(object? sender, object args)
	{
		if (closed || !remasteredShown || bridge is null || windowMinimized || IsWindowMinimized() ||
			window.RemasteredRoot.ActualWidth <= 0 || window.RemasteredRoot.ActualHeight <= 0)
		{
			UnhookRendering();
			return;
		}

		bool wantsMore = RenderOneFrameNow();
		if (!wantsMore && !frameDirty)
			UnhookRendering();
	}

	bool RenderOneFrameNow()
	{
		if (bridge is null || closed) return false;
		frameDirty = false;
		double t0 = clock.Elapsed.TotalSeconds;
		bool wantsMore = bridge.RenderFrame(t0);
		double dtMs = (clock.Elapsed.TotalSeconds - t0) * 1000.0;
		lastFrameMs = dtMs;
		if (dtMs > maxFrameMs) maxFrameMs = dtMs;
		return wantsMore;
	}

	// -------------------------------------------------------------------------
	// CoreWebView2 zero-conflict `ch: "pi-odin"` probe binding & ReplacePage
	// -------------------------------------------------------------------------

	void OnRootLayoutUpdated(object? sender, object e) => AttachWebViewIfChanged();

	void OnCoverVisibilityChanged(DependencyObject sender, DependencyProperty dp)
	{
		AttachWebViewIfChanged();
		ApplyEngineTransition();
	}

	void AttachWebViewIfChanged()
	{
		if (closed) return;
		var current = window.ClassicWebView;
		if (ReferenceEquals(current, observedWebView)) return;

		DetachObservedWebView();
		observedWebView = current;
		probeLive = false;
		transport.Disconnect(intentional: true);
		SyncF5HotKey();

		if (current is null)
		{
			ApplyEngineTransition();
			return;
		}

		current.CoreWebView2Initialized += OnCoreWebView2Initialized;
		if (current.CoreWebView2 is { } core)
			AttachCoreWebView2(core);
	}

	void DetachObservedWebView()
	{
		attachedCoreGen++;
		if (observedWebView is not null)
		{
			observedWebView.CoreWebView2Initialized -= OnCoreWebView2Initialized;
			observedWebView = null;
		}
		if (attachedCore is not null)
		{
			if (webMessageHandler is not null) attachedCore.WebMessageReceived -= webMessageHandler;
			if (navStartingHandler is not null) attachedCore.NavigationStarting -= navStartingHandler;
			webMessageHandler = null;
			navStartingHandler = null;
			attachedCore = null;
		}
	}

	void OnCoreWebView2Initialized(WebView2 sender, CoreWebView2InitializedEventArgs args)
	{
		if (closed || observedWebView is null || sender.CoreWebView2 is null) return;
		AttachCoreWebView2(sender.CoreWebView2);
	}

	async void AttachCoreWebView2(CoreWebView2 core)
	{
		if (attachedCore is not null) return;
		int gen = ++attachedCoreGen;
		attachedCore = core;

		// CsWinRT projects a fresh `CoreWebView2` wrapper instance on each event callback, so
		// `ReferenceEquals`/`Equals` against `attachedCore` returns false. Capture `gen` instead!
		TypedEventHandler<CoreWebView2, CoreWebView2WebMessageReceivedEventArgs> msgHandler =
			(s, a) => OnWebMessageReceived(gen, s, a);
		TypedEventHandler<CoreWebView2, CoreWebView2NavigationStartingEventArgs> navHandler =
			(s, a) => OnNavigationStarting(gen, s, a);
		webMessageHandler = msgHandler;
		navStartingHandler = navHandler;
		core.WebMessageReceived += msgHandler;
		core.NavigationStarting += navHandler;

		try
		{
			await core.AddScriptToExecuteOnDocumentCreatedAsync(BootstrapScript);
			if (!closed && attachedCoreGen == gen)
				await core.ExecuteScriptAsync(BootstrapScript);
		}
		catch (Exception ex)
		{
			LogDiag($"AttachCoreWebView2 error: {ex.Message}");
		}
	}

	void OnNavigationStarting(int gen, CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
	{
		if (closed || gen != attachedCoreGen) return;
		// Full document navigation invalidates the previous probe; drop cleanly to Classic until new `live`.
		probeLive = false;
		transport.Disconnect(intentional: true);
		SyncF5HotKey();
		if (remasteredShown) HideOdinImmediately(restoreWebView: true);
	}

	void OnWebMessageReceived(int gen, CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
	{
		if (closed || gen != attachedCoreGen) return;
		string raw = args.WebMessageAsJson;
		var msg = OdinControlPlane.ParseWebMessage(raw);
		if (msg.Kind == ProbeMessageKind.Ignore) return;

		switch (msg.Kind)
		{
			case ProbeMessageKind.Live:
				probeLive = true;
				SyncF5HotKey();
				EnsureBridgeCreated();
				bridge?.SendPageMessage(raw);
				SendToPage(OdinControlPlane.BuildSimpleTypeJson("ticket"));
				ApplyEngineTransition();
				break;
			case ProbeMessageKind.Route:
			case ProbeMessageKind.Areas:
				bridge?.SendPageMessage(raw);
				break;
			case ProbeMessageKind.Theme:
				if (msg.DarkTheme is { } darkTheme)
					remasteredDarkOverride = darkTheme;
				bridge?.SendPageMessage(raw);
				if (remasteredShown) SyncRemasteredAppearance();
				break;
			case ProbeMessageKind.Ticket:
				Uri? origin = Uri.TryCreate(sender.Source, UriKind.Absolute, out var src) ? src : null;
				if (OdinControlPlane.ResolveTicketUri(msg.TicketUrl, origin) is { } wsUri)
					transport.Connect(wsUri);
				break;
			case ProbeMessageKind.Toggle:
				ToggleEngine();
				break;
			case ProbeMessageKind.Painted:
				bridge?.SendPageMessage(raw);
				CompleteReturnToClassic();
				break;
		}
	}

	void SendToPage(string payloadJson)
	{
		if (closed || attachedCore is null) return;
		string script = $"window.dispatchEvent(new CustomEvent('pi-odin', {{ detail: {payloadJson} }}));";
		_ = attachedCore.ExecuteScriptAsync(script);
	}

	void SendHostContext() =>
		bridge?.SendPageMessage(OdinControlPlane.BuildHostContextJson(EffectiveRemasteredDark(), activeBackdrop));

	void SyncSafeAreasToOdin()
	{
		if (bridge is null || window.CurrentSafeAreas is not { } areas) return;
		double ts = window.CurrentTextScale;
		var bar = areas.TitlebarArea;
		bridge.SendPageMessage(OdinControlPlane.BuildAreasJson(
			areas.Insets.Top / ts, areas.Insets.Right / ts, areas.Insets.Bottom / ts, areas.Insets.Left / ts,
			bar.X / ts, bar.Y / ts, bar.Width / ts, bar.Height / ts,
			CssToPhysicalScale()));
	}

	// -------------------------------------------------------------------------
	// Geometry, Pointer, Keyboard, and IME Coordinate Mapping (P0 Spike #7)
	// -------------------------------------------------------------------------

	double RasterScale()
	{
		// Always read the monitor's XAML rasterization scale (never `panel.CompositionScaleX`, which
		// reflects `RasterizationScale * inverseDpiTransform.ScaleX == 1.0` once inverse-scaled).
		double xamlScale = window.RemasteredRoot.XamlRoot?.RasterizationScale ?? (GetWindowDpiSafe() / 96.0);
		return xamlScale > 0.0 ? xamlScale : 1.0;
	}

	double CssToPhysicalScale() => Math.Max(0.5, RasterScale() * window.CurrentTextScale);

	(float CssWidth, float CssHeight, float Scale) CurrentMetrics()
	{
		double textScale = window.CurrentTextScale;
		double cssW = window.RemasteredRoot.ActualWidth / textScale;
		double cssH = window.RemasteredRoot.ActualHeight / textScale;
		return ((float)Math.Max(0.0, cssW), (float)Math.Max(0.0, cssH), (float)CssToPhysicalScale());
	}

	void OnGeometryChanged()
	{
		if (closed) return;
		lastWindowDpi = GetWindowDpiSafe();
		focusHost.SyncPanelScale(window.RemasteredRoot.ActualWidth, window.RemasteredRoot.ActualHeight, RasterScale());
		var (cssW, cssH, scale) = CurrentMetrics();
		bridge?.Resize(cssW, cssH, scale);
		SyncSafeAreasToOdin();
		if (remasteredShown && !windowMinimized && !IsWindowMinimized())
		{
			ApplyNonClientRegions();
			ScheduleFrame();
		}
	}

	bool IsWindowMinimized() => IsIconic(hwnd) || window.IsMinimized;

	uint GetWindowDpiSafe()
	{
		uint dpi = GetDpiForWindow(hwnd);
		return dpi > 0 ? dpi : 96u;
	}

	void OnAppWindowChanged(AppWindow sender, AppWindowChangedEventArgs args)
	{
		if (closed) return;

		bool nowMinimized = IsWindowMinimized();
		if (nowMinimized)
		{
			if (!windowMinimized)
			{
				windowMinimized = true;
				UnhookRendering();
				wakeupTimer.Stop();
				clickTracker.Reset();
				wheelTracker.Reset();
				bridge?.SetActive(false);
			}
			return;
		}

		bool restoredFromMinimized = windowMinimized;
		windowMinimized = false;

		uint currentDpi = GetWindowDpiSafe();
		bool dpiChanged = currentDpi != lastWindowDpi;
		if (dpiChanged) lastWindowDpi = currentDpi;

		if (restoredFromMinimized || args.DidPresenterChange || args.DidSizeChange || args.DidVisibilityChange || dpiChanged)
		{
			focusHost.SyncPanelScale(window.RemasteredRoot.ActualWidth, window.RemasteredRoot.ActualHeight, RasterScale());
			var (cssW, cssH, scale) = CurrentMetrics();
			bridge?.Resize(cssW, cssH, scale);
			SyncSafeAreasToOdin();

			if (remasteredShown)
			{
				SyncRemasteredAppearance();
				ApplyNonClientRegions();
				if (restoredFromMinimized)
				{
					bridge?.SetActive(true);
					RenderOneFrameNow();
				}
				ScheduleFrame();
			}
		}
	}

	(float X, float Y) ToCssPoint(PointerRoutedEventArgs e)
	{
		var pt = e.GetCurrentPoint(window.RemasteredRoot).Position;
		double textScale = window.CurrentTextScale;
		return ((float)(pt.X / textScale), (float)(pt.Y / textScale));
	}

	Rect CssRectToScreen(OdinCssRect rect)
	{
		double cssToPx = CssToPhysicalScale();
		var origin = new Win32Point { X = (int)Math.Round(rect.X * cssToPx), Y = (int)Math.Round(rect.Y * cssToPx) };
		ClientToScreen(hwnd, ref origin);
		return new Rect(origin.X, origin.Y, rect.W * cssToPx, rect.H * cssToPx);
	}

	static uint CurrentModifiers()
	{
		uint m = 0;
		if (IsKeyDown(VirtualKey.Shift)) m |= 1u;
		if (IsKeyDown(VirtualKey.Control)) m |= 2u;
		if (IsKeyDown(VirtualKey.Menu)) m |= 4u;
		if (IsKeyDown(VirtualKey.LeftWindows) || IsKeyDown(VirtualKey.RightWindows)) m |= 8u;
		return m;
	}

	static unsafe uint CurrentKeyModifiers(uint vk, uint scanCode)
	{
		uint modifiers = CurrentModifiers();
		if ((modifiers & (OdinKeyForwarding.ModCtrl | OdinKeyForwarding.ModAlt)) !=
			(OdinKeyForwarding.ModCtrl | OdinKeyForwarding.ModAlt))
			return modifiers;

		byte* keyState = stackalloc byte[256];
		if (!GetKeyboardState(keyState))
			return modifiers;

		keyState[0x11] |= 0x80; // VK_CONTROL
		keyState[0x12] |= 0x80; // VK_MENU
		if ((modifiers & OdinKeyForwarding.ModShift) != 0)
			keyState[0x10] |= 0x80; // VK_SHIFT

		char* buf = stackalloc char[8];
		nint hkl = GetKeyboardLayout(0);
		int res = ToUnicodeEx(vk, scanCode, keyState, buf, 8, OdinKeyForwarding.ToUnicodeNoStateChange, hkl);
		return OdinKeyForwarding.StripAltGrModifiers(modifiers, res, new ReadOnlySpan<char>(buf, 8));
	}

	static bool IsKeyDown(VirtualKey key) =>
		InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

	static int PointerButtonFromProperties(PointerPointProperties props, int phase)
	{
		int byKind = props.PointerUpdateKind switch
		{
			PointerUpdateKind.LeftButtonPressed or PointerUpdateKind.LeftButtonReleased => 1,
			PointerUpdateKind.RightButtonPressed or PointerUpdateKind.RightButtonReleased => 2,
			PointerUpdateKind.MiddleButtonPressed or PointerUpdateKind.MiddleButtonReleased => 3,
			PointerUpdateKind.XButton1Pressed or PointerUpdateKind.XButton1Released => 4,
			PointerUpdateKind.XButton2Pressed or PointerUpdateKind.XButton2Released => 5,
			_ => 0,
		};
		if (byKind != 0 || phase != 1) return byKind;
		if (props.IsLeftButtonPressed) return 1;
		if (props.IsRightButtonPressed) return 2;
		if (props.IsMiddleButtonPressed) return 3;
		if (props.IsXButton1Pressed) return 4;
		if (props.IsXButton2Pressed) return 5;
		return 0;
	}

	static int PointerDeviceType(PointerDeviceType type) => type switch
	{
		Microsoft.UI.Input.PointerDeviceType.Touch => 1,
		Microsoft.UI.Input.PointerDeviceType.Pen => 2,
		_ => 0,
	};

	(double MaxIntervalSec, double MaxRadiusXPx, double MaxRadiusYPx) SystemDoubleClickThresholds()
	{
		uint ms = GetDoubleClickTime();
		double intervalSec = ms > 0 ? ms / 1000.0 : 0.5;
		uint dpi = GetWindowDpiSafe();
		int cx = GetSystemMetricsForDpi(SM_CXDOUBLECLK, dpi);
		int cy = GetSystemMetricsForDpi(SM_CYDOUBLECLK, dpi);
		if (cx <= 0) cx = GetSystemMetrics(SM_CXDOUBLECLK);
		if (cy <= 0) cy = GetSystemMetrics(SM_CYDOUBLECLK);
		return (intervalSec, Math.Max(2.0, cx / 2.0), Math.Max(2.0, cy / 2.0));
	}

	unsafe void DispatchPointerEvent(
		PointerRoutedEventArgs e,
		int phase,
		float dx = 0f,
		float dy = 0f,
		int? pointerTypeOverride = null,
		uint? clickCountOverride = null)
	{
		if (!remasteredShown || bridge is null) return;
		var cp = e.GetCurrentPoint(window.RemasteredRoot);
		var (x, y) = ToCssPoint(e);
		double nowSec = clock.Elapsed.TotalSeconds;
		int button = PointerButtonFromProperties(cp.Properties, phase);

		uint clickCount = clickCountOverride ?? 0u;
		if (phase == 1 && clickCountOverride is null)
		{
			double cssToPx = CssToPhysicalScale();
			var (maxInterval, maxRx, maxRy) = SystemDoubleClickThresholds();
			clickCount = clickTracker.RecordPress(button, x * cssToPx, y * cssToPx, nowSec, maxInterval, maxRx, maxRy);
		}

		var ev = new OdinNative.PiOdinPointer
		{
			StructSize = (uint)sizeof(OdinNative.PiOdinPointer),
			Phase = phase,
			Button = button,
			PointerType = pointerTypeOverride ?? PointerDeviceType(cp.PointerDeviceType),
			X = x,
			Y = y,
			Dx = dx,
			Dy = dy,
			Pressure = cp.Properties.Pressure,
			Modifiers = CurrentModifiers(),
			ClickCount = clickCount,
			TimestampSec = nowSec,
		};
		bool handled = bridge.DispatchPointer(in ev);
		// Ensure middle/back/forward mouse buttons never trigger unintended WinUI navigation in Remastered mode.
		if (handled || (phase is 1 or 2 && button is 3 or 4 or 5))
			e.Handled = true;
	}

	void OnPointerMoved(object sender, PointerRoutedEventArgs e) => DispatchPointerEvent(e, phase: 0);

	void OnPointerPressed(object sender, PointerRoutedEventArgs e)
	{
		focusHost.Focus(FocusState.Pointer);
		focusHost.CapturePointer(e.Pointer);
		DispatchPointerEvent(e, phase: 1);
	}

	void OnPointerReleased(object sender, PointerRoutedEventArgs e)
	{
		DispatchPointerEvent(e, phase: 2);
		focusHost.ReleasePointerCapture(e.Pointer);
	}

	void OnPointerCanceled(object sender, PointerRoutedEventArgs e)
	{
		clickTracker.Reset();
		wheelTracker.Reset();
		DispatchPointerEvent(e, phase: 3);
		focusHost.ReleasePointerCapture(e.Pointer);
	}

	void OnPointerExited(object sender, PointerRoutedEventArgs e) => DispatchPointerEvent(e, phase: 3);

	void OnPointerWheelChanged(object sender, PointerRoutedEventArgs e)
	{
		var props = e.GetCurrentPoint(window.RemasteredRoot).Properties;
		double nowSec = clock.Elapsed.TotalSeconds;
		bool shiftHeld = IsKeyDown(VirtualKey.Shift);
		var (pointerType, dx, dy) = wheelTracker.ClassifyAndCompute(
			props.MouseWheelDelta,
			props.IsHorizontalMouseWheel,
			nowSec,
			shiftHeld);
		DispatchPointerEvent(e, phase: 4, dx: dx, dy: dy, pointerTypeOverride: pointerType, clickCountOverride: 0u);
	}

	unsafe void OnPreviewKeyDown(object sender, KeyRoutedEventArgs e)
	{
		if (!remasteredShown || bridge is null) return;
		uint vk = (uint)e.Key;
		if (vk == OdinKeyForwarding.VkProcessKey) return;

		uint modifiers = CurrentKeyModifiers(vk, e.KeyStatus.ScanCode);
		if (OdinKeyForwarding.IsPasteShortcut(vk, modifiers))
			OdinBridge.RefreshClipboardCacheSync(hwnd);

		var ev = new OdinNative.PiOdinKey
		{
			StructSize = (uint)sizeof(OdinNative.PiOdinKey),
			Phase = 1,
			KeyCode = vk,
			ScanCode = e.KeyStatus.ScanCode,
			Modifiers = modifiers,
			IsRepeat = e.KeyStatus.WasKeyDown ? (byte)1 : (byte)0,
		};
		bool consumed = bridge.DispatchKey(in ev);
		if (consumed || OdinKeyForwarding.IsProtectedNavigationOrShortcut(vk, modifiers))
			e.Handled = true;
	}

	unsafe void OnPreviewKeyUp(object sender, KeyRoutedEventArgs e)
	{
		if (!remasteredShown || bridge is null) return;
		uint vk = (uint)e.Key;
		if (vk == OdinKeyForwarding.VkProcessKey) return;

		uint modifiers = CurrentKeyModifiers(vk, e.KeyStatus.ScanCode);
		var ev = new OdinNative.PiOdinKey
		{
			StructSize = (uint)sizeof(OdinNative.PiOdinKey),
			Phase = 2,
			KeyCode = vk,
			ScanCode = e.KeyStatus.ScanCode,
			Modifiers = modifiers,
			IsRepeat = 0,
		};
		bool consumed = bridge.DispatchKey(in ev);
		if (consumed || OdinKeyForwarding.IsProtectedNavigationOrShortcut(vk, modifiers))
			e.Handled = true;
	}

	void OnCharacterReceived(UIElement sender, CharacterReceivedRoutedEventArgs args)
	{
		if (!remasteredShown || bridge is null) return;
		char ch = args.Character;
		if (char.IsSurrogate(ch))
		{
			args.Handled = true;
		}
		string? text = charAccumulator.Feed(ch);
		if (text is null) return;
		bridge.DispatchText(text);
		args.Handled = true;
	}

	// -------------------------------------------------------------------------
	// Win32 Subclass (`Id = 2`): F5 HotKey (Spike #6), Live Resize, IMM32 IME
	// -------------------------------------------------------------------------

	unsafe void InstallSubclass()
	{
		subclassHandle = GCHandle.Alloc(this);
		subclassInstalled = SetWindowSubclass(hwnd, &SubclassProc, SubclassId, GCHandle.ToIntPtr(subclassHandle));
		if (!subclassInstalled) subclassHandle.Free();
	}

	void OnWindowActivated(object sender, WindowActivatedEventArgs args)
	{
		windowActive = args.WindowActivationState != WindowActivationState.Deactivated;
		if (windowActive)
		{
			OdinBridge.RefreshClipboardCacheSync(hwnd);
		}
		else
		{
			clickTracker.Reset();
			wheelTracker.Reset();
			charAccumulator.Reset();
		}
		SyncF5HotKey();
	}

	void SyncF5HotKey()
	{
		bool want = !closed && windowActive && probeLive && !fallbackLocked;
		if (want && !f5HotKeyRegistered)
		{
			f5HotKeyRegistered = RegisterHotKey(hwnd, F5HotKeyId, MOD_NOREPEAT, VK_F5);
		}
		else if (!want && f5HotKeyRegistered)
		{
			UnregisterHotKey(hwnd, F5HotKeyId);
			f5HotKeyRegistered = false;
		}
	}

	unsafe void OnWindowClosed(object sender, WindowEventArgs args)
	{
		closed = true;
		imeCancelGate.Reset();
		SyncF5HotKey();
		UnhookRendering();
		wakeupTimer.Stop();
		revealTimeoutTimer.Stop();
		window.RemasteredRoot.ActualThemeChanged -= OnRootActualThemeChanged;
		window.RemasteredRoot.LayoutUpdated -= OnRootLayoutUpdated;
		window.RemasteredCover.UnregisterPropertyChangedCallback(UIElement.VisibilityProperty, coverVisibilityToken);
		window.AppWindow.Changed -= OnAppWindowChanged;
		window.Activated -= OnWindowActivated;
		window.Closed -= OnWindowClosed;
		DetachObservedWebView();
		transport.Dispose();
		bridge?.Dispose();
		bridge = null;
		if (subclassInstalled)
		{
			RemoveWindowSubclass(hwnd, &SubclassProc, SubclassId);
			subclassHandle.Free();
			subclassInstalled = false;
		}
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
	static nint SubclassProc(nint hwnd, uint message, nint wParam, nint lParam, nuint id, nint data)
	{
		var self = (OdinLayer)GCHandle.FromIntPtr(data).Target!;
		try
		{
			if (message == WM_HOTKEY && wParam == F5HotKeyId && GetForegroundWindow() == hwnd)
			{
				self.window.DispatcherQueue.TryEnqueue(() =>
				{
					if (!self.closed && GetForegroundWindow() == hwnd) self.ToggleEngine();
				});
				return 0;
			}
			if (message == WM_ENTERSIZEMOVE)
			{
				self.bridge?.SetLiveResize(true);
			}
			else if (message == WM_EXITSIZEMOVE)
			{
				self.bridge?.SetLiveResize(false);
				self.ScheduleFrame();
			}
			else if (self.remasteredShown && self.bridge is not null)
			{
				if (message == OdinImeBridge.WM_IME_STARTCOMPOSITION)
				{
					if (!self.imeCancelGate.ShouldSuppress)
						self.OnImeCaret(self.lastImeCaret);
				}
				else if (message == OdinImeBridge.WM_IME_COMPOSITION)
				{
					if (self.imeCancelGate.ShouldSuppress)
						return 0;
					if (lParam == 0)
					{
						self.bridge.DispatchImeCompose("", 0, 0);
					}
					else
					{
						// Commit finalized result FIRST, then apply any remaining composition segment (`W-04`)!
						var (comp, cursorPos, result) = OdinImeBridge.ReadComposition(hwnd, lParam);
						if (result is not null) self.bridge.DispatchImeCommit(result);
						if (comp is not null) self.bridge.DispatchImeCompose(comp, cursorPos, 0);
					}
					self.OnImeCaret(self.lastImeCaret);
					return 0;
				}
				else if (message == OdinImeBridge.WM_IME_ENDCOMPOSITION)
				{
					if (!self.imeCancelGate.ShouldSuppress)
						self.bridge.DispatchImeCompose("", 0, 0);
				}
			}
		}
		catch (Exception error)
		{
			App.End(error);
		}
		return DefSubclassProc(hwnd, message, wParam, lParam);
	}

	[StructLayout(LayoutKind.Sequential)]
	struct Win32Point { public int X, Y; }

	[LibraryImport("comctl32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static unsafe partial bool SetWindowSubclass(
		nint hwnd, delegate* unmanaged[Stdcall]<nint, uint, nint, nint, nuint, nint, nint> proc, nuint id, nint data);

	[LibraryImport("comctl32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static unsafe partial bool RemoveWindowSubclass(
		nint hwnd, delegate* unmanaged[Stdcall]<nint, uint, nint, nint, nuint, nint, nint> proc, nuint id);

	[LibraryImport("comctl32.dll")]
	private static partial nint DefSubclassProc(nint hwnd, uint message, nint wParam, nint lParam);

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool RegisterHotKey(nint hwnd, int id, uint modifiers, uint key);

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool UnregisterHotKey(nint hwnd, int id);

	[LibraryImport("user32.dll")]
	private static partial nint GetForegroundWindow();

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool IsIconic(nint hwnd);

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool ClientToScreen(nint hwnd, ref Win32Point point);

	[LibraryImport("user32.dll")]
	private static partial uint GetDoubleClickTime();

	[LibraryImport("user32.dll")]
	private static partial uint GetDpiForWindow(nint hwnd);

	[LibraryImport("user32.dll")]
	private static partial int GetSystemMetrics(int nIndex);

	[LibraryImport("user32.dll")]
	private static partial int GetSystemMetricsForDpi(int nIndex, uint dpi);

	[LibraryImport("user32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static unsafe partial bool GetKeyboardState(byte* lpKeyState);

	[LibraryImport("user32.dll")]
	private static partial nint GetKeyboardLayout(uint idThread);

	[LibraryImport("user32.dll")]
	private static unsafe partial int ToUnicodeEx(
		uint wVirtKey, uint wScanCode, byte* lpKeyState, char* pwszBuff, int cchBuff, uint wFlags, nint dwhkl);
}
