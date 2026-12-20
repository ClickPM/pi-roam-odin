// Partial extension of upstream `Pi.PiWindow` compiled in the same assembly.
// Exposes internal XAML `Root`, `Cover`, active `WebView2`, `WindowState`, `SafeAreas`, and
// `UISettings` to `OdinLayer`, and coordinates Remastered `MicaBackdrop`/`DesktopAcrylicBackdrop`
// and titlebar caption button foreground glyphs with clean restoration to upstream Classic theme.
using Microsoft.UI;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Pi.Core;
using Windows.UI;

namespace Pi;

public sealed partial class PiWindow
{
	ElementTheme? savedClassicRequestedTheme;
	string? appliedRemasteredBackdrop;

	internal Grid RemasteredRoot => Root;

	internal PageCoverView RemasteredCover => Cover;

	internal WebView2? ClassicWebView => page?.View;

	internal WindowState? ClassicState => page?.State;

	internal SafeAreas? CurrentSafeAreas => layout.Areas;

	internal double CurrentTextScale => settings.TextScaleFactor > 0 ? settings.TextScaleFactor : 1.0;

	internal bool IsRemasteredDark => Dark;

	internal bool IsFullScreen => AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen;

	internal bool IsMinimized =>
		!AppWindow.IsVisible ||
		(AppWindow.Presenter is OverlappedPresenter op && op.State == OverlappedPresenterState.Minimized);

	internal void ApplyRemasteredAppearance(bool dark, string backdropMaterial)
	{
		savedClassicRequestedTheme ??= Root.RequestedTheme;

		ElementTheme targetTheme = dark ? ElementTheme.Dark : ElementTheme.Light;
		if (Root.RequestedTheme != targetTheme)
			Root.RequestedTheme = targetTheme;

		string normalized = OdinControlPlane.NormalizeBackdropMaterial(backdropMaterial);
		ApplyRemasteredBackdrop(normalized);

		// Keep Root transparent whenever a system backdrop (Mica/Acrylic) is active so L1 glass
		// compositing shines through SwapChainPanel; fall back to solid theme surface for "none".
		if (normalized != "none" && SystemBackdrop is not null)
		{
			Root.Background = new SolidColorBrush(Colors.Transparent);
		}
		else
		{
			var rgb = dark ? PageBackground.Dark : PageBackground.Light;
			Root.Background = new SolidColorBrush(Color.FromArgb(0xFF, rgb.R, rgb.G, rgb.B));
		}

		// Synchronize WinUI titlebar caption button foreground glyphs and hover/press states.
		var glyph = dark ? Colors.White : Colors.Black;
		var titleBar = AppWindow.TitleBar;
		titleBar.ButtonForegroundColor = glyph;
		titleBar.ButtonHoverForegroundColor = glyph;
		titleBar.ButtonPressedForegroundColor = glyph;
		titleBar.ButtonInactiveForegroundColor = Color.FromArgb(0x80, glyph.R, glyph.G, glyph.B);
		titleBar.ButtonHoverBackgroundColor = dark
			? Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF)
			: Color.FromArgb(0x10, 0x00, 0x00, 0x00);
		titleBar.ButtonPressedBackgroundColor = dark
			? Color.FromArgb(0x22, 0xFF, 0xFF, 0xFF)
			: Color.FromArgb(0x1C, 0x00, 0x00, 0x00);
	}

	internal void RestoreClassicAppearance()
	{
		appliedRemasteredBackdrop = null;
		try
		{
			SystemBackdrop = null;
		}
		catch
		{
			// Ignore backdrop teardown errors during shutdown.
		}

		if (savedClassicRequestedTheme is { } saved)
		{
			savedClassicRequestedTheme = null;
			if (Root.RequestedTheme != saved)
				Root.RequestedTheme = saved;
		}

		var titleBar = AppWindow.TitleBar;
		titleBar.ButtonHoverBackgroundColor = null;
		titleBar.ButtonPressedBackgroundColor = null;
		ApplyTheme();
	}

	internal void RestoreClassicCaption()
	{
		if (layout.Areas is null) return;
		// Re-trigger upstream MarkCaption based on current layout state when returning to Classic.
		layout.Cover(ClassicState is not WindowState.Shown);
	}

	void ApplyRemasteredBackdrop(string normalized)
	{
		if (appliedRemasteredBackdrop == normalized && (normalized == "none" || SystemBackdrop is not null))
			return;
		try
		{
			SystemBackdrop = normalized switch
			{
				"mica" or "mica-base" => new MicaBackdrop { Kind = MicaKind.Base },
				"mica-alt" => new MicaBackdrop { Kind = MicaKind.BaseAlt },
				"acrylic" => new DesktopAcrylicBackdrop(),
				_ => null,
			};
			appliedRemasteredBackdrop = normalized;
		}
		catch
		{
			SystemBackdrop = null;
			appliedRemasteredBackdrop = "none";
		}
	}
}
