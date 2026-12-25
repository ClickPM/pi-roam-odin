// Automated contract, ABI layout, zero-conflict HostBridge, multi-click & wheel/shortcut input,
// theme/backdrop §1.4 control-plane, titlebar Passthrough/Caption edge cases, full Phase 3 a11y
// JSON interop, and live `pi_odin.dll` P/Invoke verification suite for `hosts/windows/`.
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using Pi;
using Pi.Core;
using Windows.Graphics;

int passed = 0;
int failed = 0;

void Check(string name, Action body)
{
	try
	{
		body();
		Console.WriteLine($"  [PASS] {name}");
		passed++;
	}
	catch (Exception ex)
	{
		Console.Error.WriteLine($"  [FAIL] {name}: {ex.Message}");
		failed++;
	}
}

void Assert(bool cond, string msg)
{
	if (!cond) throw new InvalidOperationException(msg);
}

Console.WriteLine("=== PiRemastered Windows Host Contract & ABI Verification ===");

Check("ABI struct sizes match odin/abi/pi_odin.h on 64-bit", () =>
{
	Assert(OdinNative.VerifyStructSizes(), "VerifyStructSizes() failed");
	unsafe
	{
		Assert(sizeof(OdinNative.PiOdinStr) == 16, $"PiOdinStr={sizeof(OdinNative.PiOdinStr)}");
		Assert(sizeof(OdinNative.PiOdinRect) == 16, $"PiOdinRect={sizeof(OdinNative.PiOdinRect)}");
		Assert(sizeof(OdinNative.SurfaceDesc) == 32, $"SurfaceDesc={sizeof(OdinNative.SurfaceDesc)}");
		Assert(sizeof(OdinNative.PiOdinHost) == 112, $"PiOdinHost={sizeof(OdinNative.PiOdinHost)}");
		Assert(sizeof(OdinNative.PiOdinPointer) == 56, $"PiOdinPointer={sizeof(OdinNative.PiOdinPointer)}");
		Assert(sizeof(OdinNative.PiOdinKey) == 24, $"PiOdinKey={sizeof(OdinNative.PiOdinKey)}");

		OdinNative.PiOdinHost sample = default;
		byte* basePtr = (byte*)&sample;
		Assert((byte*)&sample.UserData - basePtr == 8, "UserData offset != 8");
		Assert((byte*)&sample.RequestFrame - basePtr == 16, "RequestFrame offset != 16");
		Assert((byte*)&sample.ImeCaret - basePtr == 56, "ImeCaret offset != 56");
		Assert((byte*)&sample.Log - basePtr == 96, "Log offset != 96");
		Assert((byte*)&sample.ImeCancel - basePtr == 104, "ImeCancel offset != 104");
	}
	Assert(
		OdinNative.SwapChainPanelNativeIid == new Guid("63AAD0B8-7C24-40FF-85A8-640D944CC325"),
		"WinUI 3 ISwapChainPanelNative IID mismatch");
});

Check("Zero-conflict WebMessage envelope between Pi.Core.PageReading and OdinControlPlane", () =>
{
	string odinLive = """{"ch":"pi-odin","type":"live"}""";
	string odinTicket = """{"ch":"pi-odin","type":"ticket","url":"ws://127.0.0.1:4123/x/clickpm.odin/stream?pi-roam-token=abc"}""";
	string odinThemeLight = """{"ch":"pi-odin","type":"theme","resolved":"light"}""";
	string odinThemeDark = """{"ch":"pi-odin","type":"theme","resolved":"dark"}""";
	string upstreamHello = """{"kind":"hello","version":1,"appearance":"dark"}""";

	// Upstream Pi.Core MUST silently ignore `ch: "pi-odin"` messages (no kind/version).
	Assert(PageReading.Parse(odinLive) is PageReading.Ignore, "Pi.Core did not ignore odin live");
	Assert(PageReading.Parse(odinTicket) is PageReading.Ignore, "Pi.Core did not ignore odin ticket");
	Assert(PageReading.Parse(odinThemeLight) is PageReading.Ignore, "Pi.Core did not ignore odin theme");

	// OdinControlPlane MUST silently ignore upstream HostBridge messages.
	Assert(OdinControlPlane.ParseWebMessage(upstreamHello).Kind == ProbeMessageKind.Ignore, "Odin did not ignore upstream hello");

	// OdinControlPlane parses its own channel cleanly.
	var parsedLive = OdinControlPlane.ParseWebMessage(odinLive);
	Assert(parsedLive.Kind == ProbeMessageKind.Live, "Expected Live");
	var parsedTicket = OdinControlPlane.ParseWebMessage(odinTicket);
	Assert(parsedTicket.Kind == ProbeMessageKind.Ticket && parsedTicket.TicketUrl!.Contains("pi-roam-token=abc"), "Expected Ticket");
	var parsedLight = OdinControlPlane.ParseWebMessage(odinThemeLight);
	Assert(parsedLight.Kind == ProbeMessageKind.Theme && parsedLight.DarkTheme == false, "Expected Theme light");
	var parsedDark = OdinControlPlane.ParseWebMessage(odinThemeDark);
	Assert(parsedDark.Kind == ProbeMessageKind.Theme && parsedDark.DarkTheme == true, "Expected Theme dark");
});

Check("Windows titlebar fallback height uses 48dp Tall constant (SD-A A1)", () =>
{
	Assert(OdinControlPlane.DefaultWindowsTitlebarHeightDip == 48.0, "DefaultWindowsTitlebarHeightDip != 48.0");
	Assert(Math.Abs(OdinControlPlane.ResolveTitlebarHeightCss(null, 1.0) - 48.0) < 1e-6, "Null safe area height should fall back to 48dp");
	Assert(Math.Abs(OdinControlPlane.ResolveTitlebarHeightCss(null, 1.5) - 32.0) < 1e-6, "Fallback height should divide by textScale");
	Assert(Math.Abs(OdinControlPlane.ResolveTitlebarHeightCss(60.0, 1.25) - 48.0) < 1e-6, "Reported safe area height should take precedence");
});

Check("Multi-click detection state machine (double/triple click timing & distance threshold)", () =>
{
	var tracker = new OdinClickTracker();

	// Single -> Double -> Triple -> wraps to 1 on 4th rapid press within 500ms and +-4px radius.
	Assert(tracker.RecordPress(button: 1, x: 100.0, y: 200.0, timestampSec: 1.00, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "1st click != 1");
	Assert(tracker.RecordPress(button: 1, x: 103.5, y: 196.5, timestampSec: 1.25, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 2u, "2nd click within radius != 2");
	Assert(tracker.RecordPress(button: 1, x: 102.0, y: 198.0, timestampSec: 1.50, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 3u, "3rd click within radius != 3");
	Assert(tracker.RecordPress(button: 1, x: 102.0, y: 198.0, timestampSec: 1.70, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "4th click should wrap to 1");

	// Exceeding timing threshold resets to 1.
	Assert(tracker.RecordPress(button: 1, x: 102.0, y: 198.0, timestampSec: 2.25, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "Expired interval did not reset to 1");

	// Exceeding X or Y distance threshold resets to 1.
	Assert(tracker.RecordPress(button: 1, x: 106.5, y: 198.0, timestampSec: 2.40, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "Exceeded X radius did not reset to 1");
	Assert(tracker.RecordPress(button: 1, x: 106.5, y: 202.5, timestampSec: 2.50, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "Exceeded Y radius did not reset to 1");

	// Switching mouse button (e.g. primary -> middle/back/forward) resets to 1.
	Assert(tracker.RecordPress(button: 3, x: 106.5, y: 202.5, timestampSec: 2.60, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "Button switch did not reset to 1");
	Assert(tracker.RecordPress(button: 3, x: 106.5, y: 202.5, timestampSec: 2.75, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 2u, "Middle double-click != 2");
	Assert(tracker.RecordPress(button: 4, x: 106.5, y: 202.5, timestampSec: 2.80, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "Back button != 1");
	Assert(tracker.RecordPress(button: 5, x: 106.5, y: 202.5, timestampSec: 2.85, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "Forward button != 1");

	// Explicit reset clears chain.
	tracker.Reset();
	Assert(tracker.RecordPress(button: 5, x: 106.5, y: 202.5, timestampSec: 2.90, maxIntervalSec: 0.50, maxRadiusX: 4.0, maxRadiusY: 4.0) == 1u, "Reset did not clear chain");
});

Check("Smooth wheel/trackpad classification & protected keyboard shortcut forwarding", () =>
{
	var wheel = new OdinWheelTracker();

	// Discrete mouse wheel detent (+120 = scroll up => dy = -48, PointerType = 0).
	var (pt1, dx1, dy1) = wheel.ClassifyAndCompute(wheelDelta: 120, isHorizontal: false, timestampSec: 1.00);
	Assert(pt1 == 0 && Math.Abs(dx1) < 0.01f && Math.Abs(dy1 + 48f) < 0.01f, $"Mouse vertical wheel failed: {pt1}, {dx1}, {dy1}");

	// Discrete Shift+Wheel converts vertical wheel into horizontal pan.
	var (ptShift, dxShift, dyShift) = wheel.ClassifyAndCompute(wheelDelta: -120, isHorizontal: false, timestampSec: 1.50, shiftHeld: true);
	Assert(ptShift == 0 && Math.Abs(dxShift - 48f) < 0.01f && Math.Abs(dyShift) < 0.01f, $"Shift+Wheel horizontal pan failed: {ptShift}, {dxShift}, {dyShift}");

	// Fractional precision trackpad scroll => PointerType = 3 (trackpad_wheel).
	var (pt2, dx2, dy2) = wheel.ClassifyAndCompute(wheelDelta: -30, isHorizontal: false, timestampSec: 2.00);
	Assert(pt2 == 3 && Math.Abs(dx2) < 0.01f && Math.Abs(dy2 - 12f) < 0.01f, $"Trackpad vertical smooth scroll failed: {pt2}, {dx2}, {dy2}");

	// Horizontal trackpad scroll (+15 => dx = +6, PointerType = 3).
	var (pt3, dx3, dy3) = wheel.ClassifyAndCompute(wheelDelta: 15, isHorizontal: true, timestampSec: 2.02);
	Assert(pt3 == 3 && Math.Abs(dx3 - 6f) < 0.01f && Math.Abs(dy3) < 0.01f, $"Trackpad horizontal smooth scroll failed: {pt3}, {dx3}, {dy3}");

	// Fast flick hitting 120 within 250ms hold stays trackpad_wheel (3), then returns to mouse (0) after gap.
	var (pt4, _, _) = wheel.ClassifyAndCompute(wheelDelta: 120, isHorizontal: false, timestampSec: 2.10);
	Assert(pt4 == 3, $"Trackpad gesture hold failed: {pt4}");
	var (pt5, _, _) = wheel.ClassifyAndCompute(wheelDelta: 120, isHorizontal: false, timestampSec: 2.60);
	Assert(pt5 == 0, $"Post-gesture mouse wheel reset failed: {pt5}");

	// Protected shortcuts & focus-steal keys (Tab, Shift+Tab, Escape, Arrows, Ctrl+K/N/B/W/C/V/X/A).
	uint ctrl = OdinKeyForwarding.ModCtrl;
	uint shift = OdinKeyForwarding.ModShift;
	Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x09u, 0u), "Tab must be protected");
	Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x09u, shift), "Shift+Tab must be protected");
	Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x1Bu, 0u), "Escape must be protected");
	Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x25u, 0u), "Left arrow must be protected");
	Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x26u, 0u), "Up arrow must be protected");
	Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x27u, 0u), "Right arrow must be protected");
	Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x28u, 0u), "Down arrow must be protected");
	foreach (uint vk in new uint[] { 0x4Bu, 0x4Eu, 0x42u, 0x57u, 0x43u, 0x56u, 0x58u, 0x41u })
		Assert(OdinKeyForwarding.IsProtectedNavigationOrShortcut(vk, ctrl), $"Ctrl+0x{vk:X2} must be protected");
	Assert(!OdinKeyForwarding.IsProtectedNavigationOrShortcut(0x41u, 0u), "Plain 'A' must not be pre-consumed");
	Assert(!OdinKeyForwarding.IsProtectedNavigationOrShortcut(OdinKeyForwarding.VkProcessKey, 0u), "VK_PROCESSKEY must stay unhandled for IME");
	Assert(OdinKeyForwarding.IsPasteShortcut(0x56u, ctrl), "Ctrl+V must trigger paste clipboard sync");
	Assert(OdinKeyForwarding.IsPasteShortcut(0x2Du, shift), "Shift+Insert must trigger paste clipboard sync");
	Assert(!OdinKeyForwarding.IsPasteShortcut(0x43u, ctrl), "Ctrl+C is not a paste shortcut");
});

Check("Windows AltGr modifier stripping (D10: Polish ń/ć, German @, US Ctrl+Alt+Q)", () =>
{
	uint shift = OdinKeyForwarding.ModShift;
	uint ctrl = OdinKeyForwarding.ModCtrl;
	uint alt = OdinKeyForwarding.ModAlt;
	uint ctrlAlt = ctrl | alt;

	// Polish AltGr+N -> 'ń', AltGr+C -> 'ć', German AltGr+Q -> '@' strip Ctrl+Alt.
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt, 1, "ń".AsSpan()) == 0u, "Polish AltGr+N must strip Ctrl+Alt");
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt, 1, "ć".AsSpan()) == 0u, "Polish AltGr+C must strip Ctrl+Alt");
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt, 1, "@".AsSpan()) == 0u, "German AltGr+Q must strip Ctrl+Alt");

	// Shift+AltGr producing uppercase visible char preserves Shift while stripping Ctrl+Alt.
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt | shift, 1, "Ń".AsSpan()) == shift, "Shift+AltGr must preserve Shift");

	// Dead key (ToUnicodeEx < 0) strips Ctrl+Alt.
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt, -1, "~".AsSpan()) == 0u, "AltGr dead key must strip Ctrl+Alt");

	// US layout Ctrl+Alt+Q (no translation or control character) keeps Ctrl+Alt intact.
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt, 0, ReadOnlySpan<char>.Empty) == ctrlAlt, "US Ctrl+Alt+Q (res=0) must keep Ctrl+Alt");
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt, 1, "\u0011".AsSpan()) == ctrlAlt, "Control char translation must keep Ctrl+Alt");
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrlAlt, 1, "\u007F".AsSpan()) == ctrlAlt, "DEL (0x7F) translation must keep Ctrl+Alt");

	// Non-Ctrl+Alt combinations remain untouched regardless of translated output.
	Assert(OdinKeyForwarding.StripAltGrModifiers(ctrl, 1, "c".AsSpan()) == ctrl, "Ctrl-only must stay intact");
	Assert(OdinKeyForwarding.StripAltGrModifiers(alt, 1, "@".AsSpan()) == alt, "Alt-only must stay intact");
	Assert(OdinKeyForwarding.StripAltGrModifiers(shift, 1, "A".AsSpan()) == shift, "Shift-only must stay intact");
});

Check("Windows UTF-16 surrogate pair reassembly (A7: emoji, CJK Ext B, unpaired surrogates)", () =>
{
	var acc = new OdinSurrogateAccumulator();

	// Normal BMP characters pass through; control chars are dropped.
	Assert(acc.Feed('A') == "A", "ASCII A failed");
	Assert(acc.Feed('中') == "中", "CJK BMP char failed");
	Assert(acc.Feed('\r') is null, "CR must be dropped");
	Assert(acc.Feed('\x7F') is null, "DEL must be dropped");

	// Emoji 😀 (U+1F600 = 0xD83D + 0xDE00) arrives as two char events -> combined valid UTF-8.
	Assert(acc.Feed('\uD83D') is null, "High surrogate alone must buffer");
	string? emoji = acc.Feed('\uDE00');
	Assert(emoji == "😀", $"Expected 😀, got {emoji}");
	Assert(Encoding.UTF8.GetBytes(emoji!).SequenceEqual(new byte[] { 0xF0, 0x9F, 0x98, 0x80 }), "UTF-8 encoding must not produce U+FFFD");

	// CJK Extension B 𠀀 (U+20000 = 0xD840 + 0xDC00).
	Assert(acc.Feed('\uD840') is null, "Ext B high surrogate must buffer");
	Assert(acc.Feed('\uDC00') == "\U00020000", "Ext B surrogate pair failed");

	// Unpaired low surrogate is discarded cleanly.
	Assert(acc.Feed('\uDE00') is null, "Unpaired low surrogate must be discarded");

	// Unpaired high surrogate followed by normal char discards the high surrogate and emits the normal char.
	Assert(acc.Feed('\uD83D') is null, "High surrogate must buffer");
	Assert(acc.Feed('x') == "x", "Normal char after unpaired high surrogate failed");
	Assert(acc.Feed('\uDE00') is null, "Subsequent low surrogate must not pair with cleared high");

	// Two consecutive high surrogates followed by low surrogate pairs with the second high.
	Assert(acc.Feed('\uD83D') is null, "First high must buffer");
	Assert(acc.Feed('\uD840') is null, "Second high replaces first");
	Assert(acc.Feed('\uDC00') == "\U00020000", "Low pairs with latest high");

	// Reset discards buffered high surrogate.
	Assert(acc.Feed('\uD83D') is null, "High before reset must buffer");
	acc.Reset();
	Assert(acc.Feed('\uDE00') is null, "Low after Reset must be discarded");
});

Check("Windows IME cancel suppression gate covers async queue window (S6-B B3)", () =>
{
	var gate = new OdinImeCancelGate();
	Assert(!gate.ShouldSuppress, "Fresh gate must not suppress");

	// Async request immediately suppresses WM_IME_* messages before dispatcher runs.
	gate.RequestAsyncCancel();
	Assert(gate.ShouldSuppress, "Queued async cancel must suppress immediately");
	Assert(gate.BeginQueuedCancel(), "BeginQueuedCancel should succeed with pending request");
	Assert(gate.ShouldSuppress && gate.IsCancelingNow, "Must stay suppressed during CancelComposition");
	gate.EndQueuedCancel();
	Assert(!gate.ShouldSuppress && !gate.IsCancelingNow, "Must clear after queued cancel finishes");

	// Overlapping requests stay suppressed until all complete.
	gate.RequestAsyncCancel();
	gate.RequestAsyncCancel();
	Assert(gate.BeginQueuedCancel(), "First queued cancel should run");
	gate.EndQueuedCancel();
	Assert(gate.ShouldSuppress, "Second queued cancel must keep gate suppressed");
	Assert(gate.BeginQueuedCancel(), "Second queued cancel should run");
	gate.EndQueuedCancel();
	Assert(!gate.ShouldSuppress, "Gate must clear after all queued cancels finish");

	// Failed enqueue / disposed abort cleans up cleanly without underflow.
	gate.RequestAsyncCancel();
	gate.AbandonAsyncCancel();
	Assert(!gate.ShouldSuppress, "AbandonAsyncCancel must clear suppression");
	gate.AbandonAsyncCancel();
	Assert(!gate.ShouldSuppress, "Extra abandon must not underflow");

	// Synchronous cancel works independently and composes with async cancel.
	gate.BeginSynchronousCancel();
	Assert(gate.ShouldSuppress && gate.IsCancelingNow, "Sync cancel must suppress");
	gate.EndSynchronousCancel();
	Assert(!gate.ShouldSuppress, "Sync cancel end must clear suppression");

	gate.RequestAsyncCancel();
	gate.BeginSynchronousCancel();
	gate.Reset();
	Assert(!gate.ShouldSuppress && !gate.IsCancelingNow, "Reset must clear all flags");
});

Check("Theme/backdrop & Odin -> Host §1.4 control-plane round-trips", () =>
{
	var nav = OdinControlPlane.ParseOdinPageSend("""{"type":"navigate","entry":"/w/abc","replace":true}""");
	Assert(nav.Kind == OdinPageCommandKind.Navigate && nav.Text == "/w/abc" && nav.Flag, "navigate parse failed");

	var toggle = OdinControlPlane.ParseOdinPageSend("""{"type":"toggle"}""");
	Assert(toggle.Kind == OdinPageCommandKind.Toggle, "toggle parse failed");

	var fb = OdinControlPlane.ParseOdinPageSend("""{"type":"fallback","reason":"p4 mismatch"}""");
	Assert(fb.Kind == OdinPageCommandKind.Fallback && fb.Text == "p4 mismatch", "fallback parse failed");

	var bdMica = OdinControlPlane.ParseOdinPageSend("""{"type":"backdrop","material":"mica"}""");
	Assert(bdMica.Kind == OdinPageCommandKind.Backdrop && bdMica.Text == "mica", "backdrop mica failed");
	var bdBase = OdinControlPlane.ParseOdinPageSend("""{"type":"backdrop","material":"base"}""");
	Assert(bdBase.Kind == OdinPageCommandKind.Backdrop && bdBase.Text == "mica-base", "backdrop base failed");
	var bdAcrylic = OdinControlPlane.ParseOdinPageSend("""{"type":"backdrop","material":"acrylic"}""");
	Assert(bdAcrylic.Kind == OdinPageCommandKind.Backdrop && bdAcrylic.Text == "acrylic", "backdrop acrylic failed");
	var bdNone = OdinControlPlane.ParseOdinPageSend("""{"type":"backdrop","material":"none"}""");
	Assert(bdNone.Kind == OdinPageCommandKind.Backdrop && bdNone.Text == "none", "backdrop none failed");

	var themeLight = OdinControlPlane.ParseOdinPageSend("""{"type":"theme","resolved":"light"}""");
	Assert(themeLight.Kind == OdinPageCommandKind.Theme && !themeLight.Flag && themeLight.Text == "light", "theme light failed");
	var themeDark = OdinControlPlane.ParseOdinPageSend("""{"type":"theme","dark":true}""");
	Assert(themeDark.Kind == OdinPageCommandKind.Theme && themeDark.Flag && themeDark.Text == "dark", "theme dark failed");

	var wk = OdinControlPlane.ParseOdinPageSend("""{"type":"wakeup","delayMs":200}""");
	Assert(wk.Kind == OdinPageCommandKind.Wakeup && Math.Abs(wk.Number - 200.0) < 0.01, "wakeup parse failed");

	// Outbound JSON builder round-trips.
	string hostJson = OdinControlPlane.BuildHostContextJson(dark: true, backdrop: "mica");
	Assert(hostJson.Contains("\"type\":\"host\"") && hostJson.Contains("\"platform\":\"windows\"") && hostJson.Contains("\"dark\":true") && hostJson.Contains("\"backdrop\":\"mica\""), $"Unexpected hostJson: {hostJson}");
	string areasJson = OdinControlPlane.BuildAreasJson(44, 0, 0, 0, 0, 0, 1180, 44, 1.5);
	Assert(areasJson.Contains("\"type\":\"areas\"") && areasJson.Contains("\"dpr\":1.5"), $"Unexpected areasJson: {areasJson}");
	string navJson = OdinControlPlane.BuildNavigateJson("/w/test", replace: true);
	var navRoundTrip = OdinControlPlane.ParseOdinPageSend(navJson);
	Assert(navRoundTrip.Kind == OdinPageCommandKind.Navigate && navRoundTrip.Text == "/w/test" && navRoundTrip.Flag, "navigate round-trip failed");
});

Check("Non-client Caption/Passthrough subtraction edge cases (overlapping, fullscreen, 1.25x/1.5x/2.0x DPI)", () =>
{
	// 1) Standard 1.5x DPI with two separated controls.
	var titlebar150 = new RectInt32(0, 0, 1950, 72); // 1300 CSS px @ 1.5x
	ReadOnlySpan<OdinCssRect> controls150 =
	[
		new OdinCssRect(240f, 8f, 160f, 32f),  // px [360..600]
		new OdinCssRect(1100f, 8f, 120f, 32f), // px [1650..1830]
	];
	var (pt150, cap150) = OdinControlPlane.ComputeTitlebarRegions(titlebar150, controls150, 1.5);
	Assert(pt150.Length == 2 && pt150[0] == new RectInt32(360, 12, 240, 48) && pt150[1] == new RectInt32(1650, 12, 180, 48), "1.5x passthrough failed");
	Assert(cap150.Length == 3 && cap150[0] == new RectInt32(0, 0, 360, 72) && cap150[1] == new RectInt32(600, 0, 1050, 72) && cap150[2] == new RectInt32(1830, 0, 120, 72), "1.5x caption strips failed");

	// 2) Overlapping & nested controls + out-of-band control below titlebar at 1.25x DPI.
	var titlebar125 = new RectInt32(0, 0, 1250, 55); // 1000 CSS px @ 1.25x
	ReadOnlySpan<OdinCssRect> overlapping =
	[
		new OdinCssRect(100f, 4f, 120f, 36f),  // px [125..275]
		new OdinCssRect(180f, 4f, 100f, 36f),  // px [225..350] (overlaps previous)
		new OdinCssRect(140f, 8f, 40f, 20f),   // px [175..225] (nested inside previous)
		new OdinCssRect(400f, 200f, 80f, 32f), // outside titlebar Y band (must not cut caption)
	];
	var (pt125, cap125) = OdinControlPlane.ComputeTitlebarRegions(titlebar125, overlapping, 1.25);
	Assert(pt125.Length == 4, $"Expected 4 passthrough rects at 1.25x, got {pt125.Length}");
	Assert(cap125.Length == 2, $"Expected 2 merged caption strips for overlapping controls, got {cap125.Length}");
	Assert(cap125[0] == new RectInt32(0, 0, 125, 55), $"Unexpected 1.25x cap[0]: {cap125[0]}");
	Assert(cap125[1] == new RectInt32(350, 0, 900, 55), $"Unexpected 1.25x cap[1]: {cap125[1]}");

	// 3) 2.0x DPI with non-zero left inset and control covering trailing edge.
	var titlebar200 = new RectInt32(40, 0, 1960, 88); // [40..2000]
	ReadOnlySpan<OdinCssRect> controls200 =
	[
		new OdinCssRect(0f, 6f, 100f, 30f),    // px [0..200] -> clips to [40..200]
		new OdinCssRect(900f, 6f, 200f, 30f),  // px [1800..2200] -> clips to [1800..2000]
	];
	var (pt200, cap200) = OdinControlPlane.ComputeTitlebarRegions(titlebar200, controls200, 2.0);
	Assert(pt200.Length == 2 && pt200[0] == new RectInt32(0, 12, 200, 60) && pt200[1] == new RectInt32(1800, 12, 400, 60), "2.0x passthrough failed");
	Assert(cap200.Length == 1 && cap200[0] == new RectInt32(200, 0, 1600, 88), $"Unexpected 2.0x caption: {(cap200.Length > 0 ? cap200[0].ToString() : "empty")}");

	// 4) Full-screen zero titlebar MUST yield empty passthrough and empty caption.
	var (ptFs, capFs) = OdinControlPlane.ComputeTitlebarRegions(new RectInt32(0, 0, 0, 0), controls150, 1.5);
	Assert(ptFs.Length == 0 && capFs.Length == 0, $"Fullscreen zero titlebar must yield empty regions, got pt={ptFs.Length}, cap={capFs.Length}");

	// 5) Full-width control covering entire titlebar leaves zero caption strips.
	var (_, capFull) = OdinControlPlane.ComputeTitlebarRegions(new RectInt32(0, 0, 1000, 48), [new OdinCssRect(0f, 0f, 1000f, 48f)], 1.0);
	Assert(capFull.Length == 0, $"Full-cover control should leave 0 caption strips, got {capFull.Length}");
});

Check("Same-origin ResolveTicketUri validation", () =>
{
	var localOrigin = new Uri("http://127.0.0.1:4123/w/root");
	var absOk = OdinControlPlane.ResolveTicketUri("ws://127.0.0.1:4123/x/clickpm.odin/stream?pi-roam-token=t1", localOrigin);
	Assert(absOk is not null && absOk.Scheme == "ws", "Absolute same-origin ws should pass");

	var relOk = OdinControlPlane.ResolveTicketUri("/x/clickpm.odin/stream?pi-roam-token=t2", localOrigin);
	Assert(relOk is not null && relOk.ToString() == "ws://127.0.0.1:4123/x/clickpm.odin/stream?pi-roam-token=t2", $"Unexpected relOk: {relOk}");

	var crossBad = OdinControlPlane.ResolveTicketUri("ws://evil.example:4123/x/clickpm.odin/stream?pi-roam-token=t3", localOrigin);
	Assert(crossBad is null, "Cross-origin ticket MUST be rejected");

	var radiusOrigin = new Uri("https://my-pi.rdtun.com/w/root");
	var radiusOk = OdinControlPlane.ResolveTicketUri("/x/clickpm.odin/stream?pi-roam-token=t4", radiusOrigin);
	Assert(radiusOk is not null && radiusOk.Scheme == "wss" && radiusOk.Host == "my-pi.rdtun.com", "Radius wss relative resolve failed");
});

Check("A11y snapshot parser supports full Phase 3 roles (menu, menuItem, dialog, staticText, textInput, list, listItem, button)", () =>
{
	string phase3Json = """
	{
	  "version": 1,
	  "nodes": [
	    {"id": 1, "parent": 0, "role": "window", "name": "Pi Roam Remastered", "rect": [0.0, 0.0, 1440.0, 900.0], "enabled": true, "focused": false, "selected": false, "expanded": false},
	    {"id": 11, "parent": 10, "role": "button", "name": "Classic / 经典", "rect": [1180.5, 8.0, 112.0, 28.0], "enabled": true, "focused": false, "selected": false, "expanded": false},
	    {"id": 30, "parent": 20, "role": "list", "name": "Sessions", "rect": [8.0, 120.0, 224.0, 640.0], "enabled": true, "focused": false, "selected": false, "expanded": true},
	    {"id": 1001, "parent": 30, "role": "listItem", "name": "Feature Track 3", "rect": [12.0, 128.0, 216.0, 44.0], "enabled": true, "focused": false, "selected": true, "expanded": false},
	    {"id": 41, "parent": 40, "role": "textInput", "name": "Composer", "value": "Hello Odin", "rect": [256.0, 790.0, 860.0, 84.0], "enabled": true, "focused": true, "selected": false, "expanded": false},
	    {"id": 45, "parent": 40, "role": "staticText", "name": "Assistant Reply", "value": "All systems green", "rect": [256.0, 120.0, 860.0, 40.0], "enabled": true, "focused": false, "selected": false, "expanded": false},
	    {"id": 50, "parent": 1, "role": "dialog", "name": "Command Palette", "rect": [420.0, 140.0, 600.0, 420.0], "enabled": true, "focused": false, "selected": false, "expanded": true},
	    {"id": 60, "parent": 1, "role": "menu", "name": "Quick Menu", "rect": [1100.0, 48.0, 220.0, 260.0], "enabled": true, "focused": false, "selected": false, "expanded": true},
	    {"id": 4001, "parent": 60, "role": "menuItem", "name": "Switch Backdrop", "rect": [1108.0, 56.0, 204.0, 32.0], "enabled": true, "focused": false, "selected": true, "expanded": false}
	  ]
	}
	""";
	var nodes = OdinControlPlane.ParseA11ySnapshot(Encoding.UTF8.GetBytes(phase3Json));
	Assert(nodes.Count == 9, $"Expected 9 Phase 3 a11y nodes, got {nodes.Count}");
	var byRole = nodes.ToDictionary(n => n.Role);
	foreach (string requiredRole in new[] { "window", "button", "list", "listItem", "textInput", "staticText", "dialog", "menu", "menuItem" })
		Assert(byRole.ContainsKey(requiredRole), $"Missing parsed Phase 3 role: {requiredRole}");
	Assert(byRole["textInput"].Focused && byRole["textInput"].Value == "Hello Odin", "textInput focused/value mismatch");
	Assert(byRole["listItem"].Selected && byRole["menu"].Expanded && byRole["menuItem"].Selected, "selection/expanded flags mismatch");

	// Numeric legacy role decoding parity for all Phase 3 roles.
	string legacyNumeric = """
	{"v":1,"nodes":[
	  {"id":2,"parent":1,"role":2,"label":"Btn","x":10,"y":10,"w":40,"h":20},
	  {"id":3,"parent":1,"role":3,"label":"Input","x":10,"y":40,"w":200,"h":30},
	  {"id":4,"parent":1,"role":4,"label":"List","x":10,"y":80,"w":200,"h":100},
	  {"id":5,"parent":4,"role":5,"label":"Item","x":10,"y":84,"w":200,"h":24},
	  {"id":6,"parent":1,"role":6,"label":"Static","x":10,"y":190,"w":200,"h":20},
	  {"id":7,"parent":0,"role":7,"label":"Win","x":0,"y":0,"w":800,"h":600},
	  {"id":8,"parent":1,"role":8,"label":"Menu","x":300,"y":40,"w":180,"h":120},
	  {"id":9,"parent":8,"role":9,"label":"MenuItem","x":304,"y":44,"w":172,"h":28},
	  {"id":10,"parent":1,"role":10,"label":"Dialog","x":200,"y":120,"w":400,"h":300}
	]}
	""";
	var legacyNodes = OdinControlPlane.ParseA11ySnapshot(Encoding.UTF8.GetBytes(legacyNumeric));
	Assert(legacyNodes.Count == 9, $"Expected 9 legacy nodes, got {legacyNodes.Count}");
	Assert(legacyNodes[0].Role == "button" && legacyNodes[1].Role == "textInput" && legacyNodes[2].Role == "list", "Numeric roles 2..4 failed");
	Assert(legacyNodes[3].Role == "listItem" && legacyNodes[4].Role == "staticText" && legacyNodes[5].Role == "window", "Numeric roles 5..7 failed");
	Assert(legacyNodes[6].Role == "menu" && legacyNodes[7].Role == "menuItem" && legacyNodes[8].Role == "dialog", "Numeric roles 8..10 failed");
});

// Live `pi_odin.dll` interop round-trip when DLL path is provided via PI_ODIN_DLL_DIR.
string? dllDir = Environment.GetEnvironmentVariable("PI_ODIN_DLL_DIR");
if (!string.IsNullOrWhiteSpace(dllDir) && File.Exists(Path.Combine(dllDir, "pi_odin.dll")))
{
	Check("Live C# <-> pi_odin.dll Phase 3 interop (host/areas/theme, Ctrl+K palette, a11y, hit_test, 0% GPU idle)", () =>
	{
		NativeLibrary.SetDllImportResolver(typeof(OdinNative).Assembly, (name, _, _) =>
			name == "pi_odin" ? NativeLibrary.Load(Path.Combine(dllDir, "pi_odin.dll")) : 0);

		Assert(OdinNative.pi_odin_abi_version() == 1u, "ABI version != 1");
		TestCallbacks.Reset();

		unsafe
		{
			void SendPageJson(nint view, string json)
			{
				byte[] bytes = Encoding.UTF8.GetBytes(json);
				fixed (byte* ptr = bytes)
				{
					OdinNative.pi_odin_view_page_message(view, new OdinNative.PiOdinStr { Ptr = ptr, Len = (nuint)bytes.Length });
				}
			}

			List<OdinA11yNode> ReadA11y(nint view)
			{
				nuint needed = OdinNative.pi_odin_view_a11y_snapshot(view, null, 0);
				Assert(needed > 0 && needed < 4 * 1024 * 1024, $"Unexpected a11y snapshot size: {needed}");
				byte[] buf = new byte[(int)needed];
				fixed (byte* ptr = buf)
				{
					nuint written = OdinNative.pi_odin_view_a11y_snapshot(view, ptr, needed);
					return OdinControlPlane.ParseA11ySnapshot(buf.AsSpan(0, (int)Math.Min(written, (nuint)buf.Length)));
				}
			}

			var host = new OdinNative.PiOdinHost
			{
				StructSize = (uint)sizeof(OdinNative.PiOdinHost),
				RequestFrame = &TestCallbacks.OnRequestFrame,
				PageSend = &TestCallbacks.OnPageSend,
				TitlebarControls = &TestCallbacks.OnTitlebarControls,
				Log = &TestCallbacks.OnLog,
				ImeCancel = &TestCallbacks.OnImeCancel,
			};
			nint eng = OdinNative.pi_odin_engine_create(in host);
			Assert(eng != 0, "pi_odin_engine_create returned 0");
			try
			{
				var desc = new OdinNative.SurfaceDesc
				{
					StructSize = (uint)sizeof(OdinNative.SurfaceDesc),
					Kind = OdinNative.SurfaceKind.SwapChainPanel,
					NativeHandle = 0, // headless smoke test
					Width = 1440f,
					Height = 900f,
					Scale = 1.5f,
				};
				nint view = OdinNative.pi_odin_view_create(eng, in desc);
				Assert(view != 0, "pi_odin_view_create returned 0");
				try
				{
					// 1) Inactive frame MUST strictly return false (0% GPU in Classic/minimized mode).
					Assert(!OdinNative.pi_odin_view_frame(view, 0.016), "Inactive view_frame returned true");

					// 2) Send host, areas, and theme messages.
					SendPageJson(view, OdinControlPlane.BuildHostContextJson(dark: true, backdrop: "mica"));
					SendPageJson(view, OdinControlPlane.BuildAreasJson(44, 0, 0, 0, 0, 0, 1280, 44, 1.5));
					SendPageJson(view, """{"type":"theme","resolved":"light"}""");
					SendPageJson(view, """{"type":"theme","resolved":"dark"}""");

					OdinNative.pi_odin_view_set_active(view, true);
					_ = OdinNative.pi_odin_view_frame(view, 1.0);
					Assert(TestCallbacks.TitlebarControlRectCount > 0, "Expected live titlebar_controls rects from pi_odin.dll");

					// 3) Parse initial a11y snapshot nodes.
					var initialNodes = ReadA11y(view);
					Assert(initialNodes.Count >= 4, $"Expected >= 4 initial a11y nodes, got {initialNodes.Count}");
					Assert(initialNodes.Any(n => n.Role == "button"), "Expected button role in live a11y tree");

					// 4) Dispatch Ctrl+K (0x4B, modifiers=2) to open Command Palette and verify dialog node appears.
					var ctrlK = new OdinNative.PiOdinKey
					{
						StructSize = (uint)sizeof(OdinNative.PiOdinKey),
						Phase = 1,
						KeyCode = 0x4Bu,
						ScanCode = 0x25u,
						Modifiers = OdinKeyForwarding.ModCtrl,
						IsRepeat = 0,
					};
					Assert(OdinNative.pi_odin_view_key(view, in ctrlK), "Ctrl+K should be consumed by pi_odin.dll");
					_ = OdinNative.pi_odin_view_frame(view, 1.016);
					var paletteNodes = ReadA11y(view);
					Assert(paletteNodes.Any(n => n.Role == "dialog"), "Expected dialog node in a11y snapshot after Ctrl+K");

					// Dismiss palette with Escape (0x1B).
					var esc = new OdinNative.PiOdinKey
					{
						StructSize = (uint)sizeof(OdinNative.PiOdinKey),
						Phase = 1,
						KeyCode = 0x1Bu,
						ScanCode = 0x01u,
						Modifiers = 0u,
						IsRepeat = 0,
					};
					Assert(OdinNative.pi_odin_view_key(view, in esc), "Escape should dismiss Command Palette");
					_ = OdinNative.pi_odin_view_frame(view, 1.032);
					var postEscNodes = ReadA11y(view);
					Assert(!postEscNodes.Any(n => n.Role == "dialog"), "Dialog node should disappear after Escape");

					// 5) Hit-test titlebar control vs open titlebar drag area.
					var firstCtrl = TestCallbacks.FirstTitlebarRect;
					var hitCtrl = OdinNative.pi_odin_view_hit_test(view, firstCtrl.X + firstCtrl.W * 0.5f, firstCtrl.Y + firstCtrl.H * 0.5f);
					Assert(hitCtrl == OdinNative.HitKind.Control, $"Expected HitKind.Control inside reported titlebar rect, got {hitCtrl}");
					var hitDrag = OdinNative.pi_odin_view_hit_test(view, 720f, 12f);
					Assert(hitDrag is OdinNative.HitKind.Drag or OdinNative.HitKind.Control, $"Unexpected titlebar hit_test result: {hitDrag}");

					// 6) Strict 0% GPU idle frame assertion: advance past any reveal animations, then verify idle returns false.
					double t = 5.0;
					bool wantsMore = true;
					for (int i = 0; i < 16 && wantsMore; i++)
					{
						t += 0.25;
						wantsMore = OdinNative.pi_odin_view_frame(view, t);
					}
					Assert(!wantsMore, "Active view failed to settle to idle (wantsMore stayed true)");
					Assert(!OdinNative.pi_odin_view_frame(view, t + 0.016), "Idle frame MUST return false (0% GPU)");

					// Deactivating returns immediately to 0% GPU even after resize.
					OdinNative.pi_odin_view_set_active(view, false);
					OdinNative.pi_odin_view_resize(view, 1280f, 800f, 1.25f);
					Assert(!OdinNative.pi_odin_view_frame(view, t + 0.032), "Deactivated view after resize MUST return false");
				}
				finally
				{
					OdinNative.pi_odin_view_destroy(view);
				}
			}
			finally
			{
				OdinNative.pi_odin_engine_destroy(eng);
			}
		}
	});
}

Console.WriteLine($"Result: {passed} passed, {failed} failed.");
return failed == 0 ? 0 : 1;

static unsafe class TestCallbacks
{
	public static int FrameRequestCount;
	public static int TitlebarControlRectCount;
	public static OdinCssRect FirstTitlebarRect;

	public static void Reset()
	{
		FrameRequestCount = 0;
		TitlebarControlRectCount = 0;
		FirstTitlebarRect = default;
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void OnRequestFrame(nint u, nint v)
	{
		FrameRequestCount++;
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void OnPageSend(nint u, nint v, OdinNative.PiOdinStr json) { }

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void OnTitlebarControls(nint u, nint v, OdinNative.PiOdinRect* r, nuint c)
	{
		TitlebarControlRectCount = (int)c;
		if (c > 0 && r != null)
			FirstTitlebarRect = new OdinCssRect(r[0].X, r[0].Y, r[0].W, r[0].H);
	}

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void OnLog(nint u, int lvl, OdinNative.PiOdinStr msg) { }

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void OnImeCancel(nint u, nint v) { }
}
