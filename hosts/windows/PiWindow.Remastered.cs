// Partial extension of upstream `Pi.PiWindow` compiled in the same assembly.
// Exposes internal XAML `Root`, `Cover`, active `WebView2`, `WindowState`, `SafeAreas`, and
// `UISettings` to `OdinLayer` with compile-time type safety and zero upstream source edits.
using Microsoft.UI.Xaml.Controls;
using Pi.Core;

namespace Pi;

public sealed partial class PiWindow
{
	internal Grid RemasteredRoot => Root;

	internal PageCoverView RemasteredCover => Cover;

	internal WebView2? ClassicWebView => page?.View;

	internal WindowState? ClassicState => page?.State;

	internal SafeAreas? CurrentSafeAreas => layout.Areas;

	internal double CurrentTextScale => settings.TextScaleFactor > 0 ? settings.TextScaleFactor : 1.0;

	internal bool IsRemasteredDark => Dark;

	internal void RestoreClassicCaption()
	{
		if (layout.Areas is null) return;
		// Re-trigger upstream MarkCaption based on current layout state when returning to Classic.
		layout.Cover(ClassicState is not WindowState.Shown);
	}
}
