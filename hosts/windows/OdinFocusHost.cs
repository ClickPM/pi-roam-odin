// Focusable WinUI 3 host control wrapping `SwapChainPanel` with:
// - Inverse DPI `ScaleTransform(1 / CompositionScaleX, 1 / CompositionScaleY)` compensating for
//   `wgpu` omitting `IDXGISwapChain2::SetMatrixTransform` (P0 Spike #7);
// - Cursor updates via `UIElement.ProtectedCursor` (`InputSystemCursor`);
// - Native UI Automation (`AutomationPeer`) tree materialized from `pi_odin_view_a11y_snapshot`;
// - Native Windows Chinese IME (`IMM32` `WM_IME_*` + `ImmSetCandidateWindow` / `ImmSetCompositionWindow`)
//   for unpackaged WinUI 3 Desktop windows, keeping candidate popups pinned to Odin's `ime_caret`.
using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;

namespace Pi;

sealed partial class OdinFocusHost : ContentControl
{
	readonly SwapChainPanel panel;
	readonly ScaleTransform inverseDpiTransform = new();
	Func<List<OdinA11yNode>>? a11yProvider;
	Action<ulong, int>? a11yAction;
	Func<OdinCssRect, Rect>? cssToScreenRect;

	public OdinFocusHost()
	{
		panel = new SwapChainPanel
		{
			RenderTransformOrigin = new Point(0, 0),
			RenderTransform = inverseDpiTransform,
			HorizontalAlignment = HorizontalAlignment.Left,
			VerticalAlignment = VerticalAlignment.Top,
		};

		// Host `SwapChainPanel` inside an unclipped `Canvas` with a transparent hit-test surface:
		// 1. `Canvas` measures children with `(Infinity, Infinity)` so WinUI 3 never applies a pre-transform
		//    `LayoutClip` to the physical-pixel-sized `SwapChainPanel` on 125%/150%/175%/200% DPI monitors.
		// 2. A transparent `Background` guarantees pointer hit-testing across the entire Odin surface.
		var canvas = new Canvas { Background = new SolidColorBrush(Colors.Transparent) };
		Canvas.SetLeft(panel, 0);
		Canvas.SetTop(panel, 0);
		canvas.Children.Add(panel);

		IsTabStop = true;
		UseSystemFocusVisuals = false;
		XYFocusKeyboardNavigation = XYFocusKeyboardNavigationMode.Disabled;
		TabFocusNavigation = KeyboardNavigationMode.Cycle;
		HorizontalAlignment = HorizontalAlignment.Stretch;
		VerticalAlignment = VerticalAlignment.Stretch;
		HorizontalContentAlignment = HorizontalAlignment.Stretch;
		VerticalContentAlignment = VerticalAlignment.Stretch;
		Background = new SolidColorBrush(Colors.Transparent);
		Content = canvas;
		Visibility = Visibility.Collapsed;
		IsHitTestVisible = false;
	}

	public SwapChainPanel Panel => panel;

	public double CompositionScaleX => XamlRoot?.RasterizationScale ?? 1.0;

	public double CompositionScaleY => XamlRoot?.RasterizationScale ?? 1.0;

	public void BindAccessibility(
		Func<List<OdinA11yNode>> provider,
		Action<ulong, int> performAction,
		Func<OdinCssRect, Rect> toScreenRect)
	{
		a11yProvider = provider;
		a11yAction = performAction;
		cssToScreenRect = toScreenRect;
	}

	public void SyncPanelScale(double rootWidthDip, double rootHeightDip, double rasterScale)
	{
		double s = rasterScale > 0.0 ? rasterScale : (XamlRoot?.RasterizationScale ?? 1.0);
		if (s <= 0.0) s = 1.0;
		inverseDpiTransform.ScaleX = 1.0 / s;
		inverseDpiTransform.ScaleY = 1.0 / s;
		// Ceiling physical pixels matches Odin `physical_pixels` (`math.ceil`) to eliminate 1px fractional-DPI seams (`W-14`).
		panel.Width = Math.Max(1.0, Math.Ceiling(rootWidthDip * s));
		panel.Height = Math.Max(1.0, Math.Ceiling(rootHeightDip * s));
	}

	public void SetCursor(OdinNative.CursorKind cursor)
	{
		var shape = cursor switch
		{
			OdinNative.CursorKind.Pointer => InputSystemCursorShape.Hand,
			OdinNative.CursorKind.IBeam => InputSystemCursorShape.IBeam,
			OdinNative.CursorKind.ResizeEW => InputSystemCursorShape.SizeWestEast,
			OdinNative.CursorKind.ResizeNS => InputSystemCursorShape.SizeNorthSouth,
			_ => InputSystemCursorShape.Arrow,
		};
		ProtectedCursor = InputSystemCursor.Create(shape);
	}

	public void NotifyA11yStructureChanged()
	{
		if (FrameworkElementAutomationPeer.FromElement(this) is OdinHostAutomationPeer peer)
			peer.NotifyTreeChanged();
	}

	internal List<OdinA11yNode> SnapshotNodes() => a11yProvider?.Invoke() ?? [];

	internal void InvokeNode(ulong nodeId) => a11yAction?.Invoke(nodeId, 1);

	internal void FocusNode(ulong nodeId) => a11yAction?.Invoke(nodeId, 2);

	internal Rect ToScreenRect(OdinCssRect rect) => cssToScreenRect?.Invoke(rect) ?? new Rect(rect.X, rect.Y, rect.W, rect.H);

	protected override AutomationPeer OnCreateAutomationPeer() => new OdinHostAutomationPeer(this);
}

sealed partial class OdinHostAutomationPeer : FrameworkElementAutomationPeer
{
	readonly OdinFocusHost host;
	readonly List<AutomationPeer> children = [];

	public OdinHostAutomationPeer(OdinFocusHost owner) : base(owner)
	{
		host = owner;
	}

	public void NotifyTreeChanged()
	{
		RebuildChildren();
		RaiseAutomationEvent(AutomationEvents.StructureChanged);
	}

	protected override string GetClassNameCore() => nameof(OdinFocusHost);

	protected override string GetNameCore() => "Pi Roam Remastered Surface";

	protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Group;

	protected override IList<AutomationPeer> GetChildrenCore()
	{
		if (children.Count == 0 && host.Visibility == Visibility.Visible)
			RebuildChildren();
		return children;
	}

	void RebuildChildren()
	{
		children.Clear();
		if (host.Visibility != Visibility.Visible) return;
		foreach (var node in host.SnapshotNodes())
			children.Add(new OdinNodeAutomationPeer(host, node));
	}
}

sealed partial class OdinNodeAutomationPeer : AutomationPeer, IInvokeProvider
{
	readonly OdinFocusHost host;
	readonly OdinA11yNode node;

	public OdinNodeAutomationPeer(OdinFocusHost host, OdinA11yNode node)
	{
		this.host = host;
		this.node = node;
	}

	public void Invoke() => host.InvokeNode(node.Id);

	protected override object? GetPatternCore(PatternInterface patternInterface) =>
		patternInterface == PatternInterface.Invoke && node.Role is "button" or "menuItem" or "listItem"
			? this
			: base.GetPatternCore(patternInterface);

	protected override string GetNameCore() => node.Name;

	protected override string GetAutomationIdCore() => $"pi-odin-{node.Id}";

	protected override string GetClassNameCore() => "OdinNode";

	protected override bool IsEnabledCore() => node.Enabled;

	protected override bool IsKeyboardFocusableCore() => node.Role is "button" or "textInput" or "menuItem" or "listItem";

	protected override bool HasKeyboardFocusCore() => node.Focused;

	protected override void SetFocusCore() => host.FocusNode(node.Id);

	protected override Rect GetBoundingRectangleCore() => host.ToScreenRect(node.Rect);

	protected override AutomationControlType GetAutomationControlTypeCore() => node.Role switch
	{
		"button" => AutomationControlType.Button,
		"textInput" => AutomationControlType.Edit,
		"list" => AutomationControlType.List,
		"listItem" => AutomationControlType.ListItem,
		"staticText" => AutomationControlType.Text,
		"menu" => AutomationControlType.Menu,
		"menuItem" => AutomationControlType.MenuItem,
		"dialog" or "window" => AutomationControlType.Window,
		_ => AutomationControlType.Group,
	};
}

/// <summary>
/// Win32 IMM32 bridge positioning the native CJK IME composition/candidate window at Odin's
/// `ime_caret` client physical-pixel coordinates and streaming marked/committed UTF-8 text into
/// `pi_odin_view_ime_compose` / `pi_odin_view_ime_commit`.
/// </summary>
static unsafe partial class OdinImeBridge
{
	public const uint WM_IME_STARTCOMPOSITION = 0x010D;
	public const uint WM_IME_ENDCOMPOSITION = 0x010E;
	public const uint WM_IME_COMPOSITION = 0x010F;

	const uint GCS_COMPSTR = 0x0008;
	const uint GCS_CURSORPOS = 0x0080;
	const uint GCS_RESULTSTR = 0x0800;
	const uint CFS_POINT = 0x0002;
	const uint CFS_EXCLUDE = 0x0080;
	const uint NI_COMPOSITIONSTR = 0x0015;
	const uint CPS_CANCEL = 0x0004;

	public static void CancelComposition(nint hwnd)
	{
		if (hwnd == 0) return;
		nint himc = ImmGetContext(hwnd);
		if (himc == 0) return;
		try
		{
			_ = ImmNotifyIME(himc, NI_COMPOSITIONSTR, CPS_CANCEL, 0);
		}
		finally
		{
			ImmReleaseContext(hwnd, himc);
		}
	}

	public static void UpdateCaretPosition(nint hwnd, int clientX, int clientY, int clientHeight)
	{
		if (hwnd == 0) return;
		nint himc = ImmGetContext(hwnd);
		if (himc == 0) return;
		try
		{
			var comp = new COMPOSITIONFORM
			{
				dwStyle = CFS_POINT,
				ptCurrentPos = new POINT { X = clientX, Y = clientY },
			};
			ImmSetCompositionWindow(himc, ref comp);

			var cand = new CANDIDATEFORM
			{
				dwIndex = 0,
				dwStyle = CFS_EXCLUDE,
				ptCurrentPos = new POINT { X = clientX, Y = clientY + Math.Max(16, clientHeight) },
				rcArea = new RECT
				{
					Left = clientX,
					Top = clientY,
					Right = clientX + 2,
					Bottom = clientY + Math.Max(16, clientHeight),
				},
			};
			ImmSetCandidateWindow(himc, ref cand);
		}
		finally
		{
			ImmReleaseContext(hwnd, himc);
		}
	}

	public static (string? Composition, int CursorPos, string? Result) ReadComposition(nint hwnd, nint lParam)
	{
		if (hwnd == 0) return (null, 0, null);
		nint himc = ImmGetContext(hwnd);
		if (himc == 0) return (null, 0, null);
		try
		{
			uint flags = (uint)lParam;
			string? comp = (flags & GCS_COMPSTR) != 0 ? ReadImmString(himc, GCS_COMPSTR) : null;
			int utf16Cursor = (flags & GCS_CURSORPOS) != 0 ? (int)ImmGetCompositionStringW(himc, GCS_CURSORPOS, null, 0) : (comp?.Length ?? 0);
			int cursorRunes = comp is not null ? CountRunesInUtf16Prefix(comp, utf16Cursor) : 0;
			string? result = (flags & GCS_RESULTSTR) != 0 ? ReadImmString(himc, GCS_RESULTSTR) : null;
			return (comp, cursorRunes, result);
		}
		finally
		{
			ImmReleaseContext(hwnd, himc);
		}
	}

	static int CountRunesInUtf16Prefix(string text, int utf16Len)
	{
		int limit = Math.Clamp(utf16Len, 0, text.Length);
		int runes = 0;
		for (int i = 0; i < limit; i++)
		{
			if (char.IsHighSurrogate(text[i]) && i + 1 < limit && char.IsLowSurrogate(text[i + 1]))
				i++;
			runes++;
		}
		return runes;
	}

	static string ReadImmString(nint himc, uint index)
	{
		int bytes = ImmGetCompositionStringW(himc, index, null, 0);
		if (bytes <= 0) return "";
		char[] chars = new char[bytes / 2];
		fixed (char* ptr = chars)
		{
			int read = ImmGetCompositionStringW(himc, index, ptr, (uint)bytes);
			return read > 0 ? new string(chars, 0, read / 2) : "";
		}
	}

	[StructLayout(LayoutKind.Sequential)]
	struct POINT { public int X, Y; }

	[StructLayout(LayoutKind.Sequential)]
	struct RECT { public int Left, Top, Right, Bottom; }

	[StructLayout(LayoutKind.Sequential)]
	struct COMPOSITIONFORM
	{
		public uint dwStyle;
		public POINT ptCurrentPos;
		public RECT rcArea;
	}

	[StructLayout(LayoutKind.Sequential)]
	struct CANDIDATEFORM
	{
		public uint dwIndex;
		public uint dwStyle;
		public POINT ptCurrentPos;
		public RECT rcArea;
	}

	[LibraryImport("imm32.dll")]
	private static partial nint ImmGetContext(nint hwnd);

	[LibraryImport("imm32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool ImmReleaseContext(nint hwnd, nint himc);

	[LibraryImport("imm32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool ImmSetCompositionWindow(nint himc, ref COMPOSITIONFORM lpCompForm);

	[LibraryImport("imm32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool ImmSetCandidateWindow(nint himc, ref CANDIDATEFORM lpCandidate);

	[LibraryImport("imm32.dll")]
	private static partial int ImmGetCompositionStringW(nint himc, uint dwIndex, void* lpBuf, uint dwBufLen);

	[LibraryImport("imm32.dll")]
	[return: MarshalAs(UnmanagedType.Bool)]
	private static partial bool ImmNotifyIME(nint himc, uint dwAction, uint dwIndex, uint dwValue);
}
