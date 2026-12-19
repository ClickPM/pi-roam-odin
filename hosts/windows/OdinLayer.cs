// WinUI 3 Dual-Engine compositor layer (`OdinLayer`):
// - Inserts a focusable host control wrapping `SwapChainPanel` at `Root.Children.Insert(1, ...)`
//   with `Canvas.ZIndex = 1`: above `WebView2` (`ZIndex = 0`), beneath `Cover` (`ZIndex = 1`, later
//   child order) and `UpdateBar` (`ZIndex = 2`), and before `WebView2` in the UI Automation tree.
// - Compensates for `wgpu` omitting `IDXGISwapChain2::SetMatrixTransform` via an inverse
//   `ScaleTransform(1 / CompositionScaleX, 1 / CompositionScaleY)`.
// - Sets `InputNonClientPointerSource` `NonClientRegionKind.Passthrough` rects for Odin's titlebar
//   controls while Remastered is active, and clears them when returning to Classic.
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;

namespace Pi;

sealed class OdinLayer
{
	readonly PiWindow window;
	readonly ContentControl focusHost;
	readonly SwapChainPanel panel;
	readonly ScaleTransform inverseDpiTransform = new();
	bool remasteredActive;

	OdinLayer(PiWindow window)
	{
		this.window = window;
		panel = new SwapChainPanel
		{
			RenderTransformOrigin = new Point(0, 0),
			RenderTransform = inverseDpiTransform,
		};
		panel.CompositionScaleChanged += OnCompositionScaleChanged;

		focusHost = new ContentControl
		{
			IsTabStop = true,
			HorizontalContentAlignment = HorizontalAlignment.Stretch,
			VerticalContentAlignment = VerticalAlignment.Stretch,
			Content = panel,
			Visibility = Visibility.Collapsed,
			IsHitTestVisible = false,
		};
		Canvas.SetZIndex(focusHost, 1);

		var toggleShortcut = new KeyboardAccelerator { Key = VirtualKey.F5 };
		toggleShortcut.Invoked += (_, args) =>
		{
			args.Handled = true;
			ToggleEngine();
		};
		focusHost.KeyboardAccelerators.Add(toggleShortcut);

		// Index 1 places Odin after KeyboardHold (0) and before Cover, UpdateBar, and dynamically added WebView2.
		window.RemasteredRoot.Children.Insert(1, focusHost);
		window.RemasteredRoot.SizeChanged += (_, _) => SyncPanelScale();
	}

	public static OdinLayer Attach(PiWindow window) => new(window);

	public void ToggleEngine()
	{
		remasteredActive = !remasteredActive;
		if (remasteredActive)
		{
			SyncPanelScale();
			focusHost.Visibility = Visibility.Visible;
			focusHost.IsHitTestVisible = true;
			if (window.ClassicWebView is { } web) web.Visibility = Visibility.Collapsed;
			focusHost.Focus(FocusState.Programmatic);
		}
		else
		{
			ClearPassthroughRegions();
			if (window.ClassicWebView is { } web)
			{
				web.Visibility = Visibility.Visible;
				web.Focus(FocusState.Programmatic);
			}
			focusHost.IsHitTestVisible = false;
			focusHost.Visibility = Visibility.Collapsed;
		}
	}

	public void UpdatePassthroughRegions(ReadOnlySpan<RectInt32> controlRectsPx)
	{
		if (!remasteredActive) return;
		var source = InputNonClientPointerSource.GetForWindowId(window.AppWindow.Id);
		if (controlRectsPx.IsEmpty)
		{
			source.ClearRegionRects(NonClientRegionKind.Passthrough);
		}
		else
		{
			source.SetRegionRects(NonClientRegionKind.Passthrough, controlRectsPx.ToArray());
		}
	}

	void ClearPassthroughRegions()
	{
		var source = InputNonClientPointerSource.GetForWindowId(window.AppWindow.Id);
		source.ClearRegionRects(NonClientRegionKind.Passthrough);
	}

	void OnCompositionScaleChanged(SwapChainPanel sender, object args) => SyncPanelScale();

	void SyncPanelScale()
	{
		double sx = panel.CompositionScaleX > 0 ? panel.CompositionScaleX : 1.0;
		double sy = panel.CompositionScaleY > 0 ? panel.CompositionScaleY : 1.0;
		inverseDpiTransform.ScaleX = 1.0 / sx;
		inverseDpiTransform.ScaleY = 1.0 / sy;
		panel.Width = Math.Max(1.0, window.RemasteredRoot.ActualWidth * sx);
		panel.Height = Math.Max(1.0, window.RemasteredRoot.ActualHeight * sy);
	}
}
