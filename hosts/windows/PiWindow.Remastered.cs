// Partial extension of upstream `Pi.PiWindow` compiled in the same assembly.
// Exposes internal XAML `Root`, active `WebView2`, and `SafeAreas` to `OdinLayer` with compile-time
// type safety and zero upstream source edits.
using Microsoft.UI.Xaml.Controls;
using Pi.Core;

namespace Pi;

public sealed partial class PiWindow
{
	internal Grid RemasteredRoot => Root;

	internal WebView2? ClassicWebView => page?.View;

	internal WindowState? ClassicState => page?.State;

	internal SafeAreas? CurrentSafeAreas => layout.Areas;
}
