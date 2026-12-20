// Automated contract, ABI layout, zero-conflict HostBridge, titlebar Passthrough/Caption math,
// a11y JSON interop, and live `pi_odin.dll` P/Invoke verification suite for `hosts/windows/`.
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
		Assert(sizeof(OdinNative.PiOdinHost) == 104, $"PiOdinHost={sizeof(OdinNative.PiOdinHost)}");
		Assert(sizeof(OdinNative.PiOdinPointer) == 56, $"PiOdinPointer={sizeof(OdinNative.PiOdinPointer)}");
		Assert(sizeof(OdinNative.PiOdinKey) == 24, $"PiOdinKey={sizeof(OdinNative.PiOdinKey)}");
	}
	Assert(
		OdinNative.SwapChainPanelNativeIid == new Guid("63AAD0B8-7C24-40FF-85A8-640D944CC325"),
		"WinUI 3 ISwapChainPanelNative IID mismatch");
});

Check("Zero-conflict WebMessage envelope between Pi.Core.PageReading and OdinControlPlane", () =>
{
	string odinLive = """{"ch":"pi-odin","type":"live"}""";
	string odinTicket = """{"ch":"pi-odin","type":"ticket","url":"ws://127.0.0.1:4123/x/clickpm.odin/stream?pi-roam-token=abc"}""";
	string upstreamHello = """{"kind":"hello","version":1,"appearance":"dark"}""";

	// Upstream Pi.Core MUST silently ignore `ch: "pi-odin"` messages (no kind/version).
	Assert(PageReading.Parse(odinLive) is PageReading.Ignore, "Pi.Core did not ignore odin live");
	Assert(PageReading.Parse(odinTicket) is PageReading.Ignore, "Pi.Core did not ignore odin ticket");

	// OdinControlPlane MUST silently ignore upstream HostBridge messages.
	Assert(OdinControlPlane.ParseWebMessage(upstreamHello).Kind == ProbeMessageKind.Ignore, "Odin did not ignore upstream hello");

	// OdinControlPlane parses its own channel cleanly.
	var parsedLive = OdinControlPlane.ParseWebMessage(odinLive);
	Assert(parsedLive.Kind == ProbeMessageKind.Live, "Expected Live");
	var parsedTicket = OdinControlPlane.ParseWebMessage(odinTicket);
	Assert(parsedTicket.Kind == ProbeMessageKind.Ticket && parsedTicket.TicketUrl!.Contains("pi-roam-token=abc"), "Expected Ticket");
});

Check("Odin -> Host page_send protocol v1 §1.4 commands", () =>
{
	var nav = OdinControlPlane.ParseOdinPageSend("""{"type":"navigate","entry":"/w/abc","replace":true}""");
	Assert(nav.Kind == OdinPageCommandKind.Navigate && nav.Text == "/w/abc" && nav.Flag, "navigate parse failed");

	var toggle = OdinControlPlane.ParseOdinPageSend("""{"type":"toggle"}""");
	Assert(toggle.Kind == OdinPageCommandKind.Toggle, "toggle parse failed");

	var fb = OdinControlPlane.ParseOdinPageSend("""{"type":"fallback","reason":"p4 mismatch"}""");
	Assert(fb.Kind == OdinPageCommandKind.Fallback && fb.Text == "p4 mismatch", "fallback parse failed");

	var bd = OdinControlPlane.ParseOdinPageSend("""{"type":"backdrop","material":"acrylic"}""");
	Assert(bd.Kind == OdinPageCommandKind.Backdrop && bd.Text == "acrylic", "backdrop parse failed");

	var wk = OdinControlPlane.ParseOdinPageSend("""{"type":"wakeup","delayMs":200}""");
	Assert(wk.Kind == OdinPageCommandKind.Wakeup && Math.Abs(wk.Number - 200.0) < 0.01, "wakeup parse failed");
});

Check("P0 Spike #3 Titlebar Passthrough & Caption subtraction math at 1.5x DPI", () =>
{
	var titlebarPx = new RectInt32(0, 0, 1950, 72); // 1300 CSS px @ 1.5x
	ReadOnlySpan<OdinCssRect> controls =
	[
		new OdinCssRect(240f, 8f, 160f, 32f),  // fused tab: px [360..600]
		new OdinCssRect(1100f, 8f, 120f, 32f), // classic pill: px [1650..1830]
	];
	var (passthrough, caption) = OdinControlPlane.ComputeTitlebarRegions(titlebarPx, controls, 1.5);
	Assert(passthrough.Length == 2, $"Expected 2 passthrough rects, got {passthrough.Length}");
	Assert(passthrough[0] == new RectInt32(360, 12, 240, 48), $"Unexpected passthrough[0]: {passthrough[0]}");
	Assert(passthrough[1] == new RectInt32(1650, 12, 180, 48), $"Unexpected passthrough[1]: {passthrough[1]}");

	// Caption drag strips MUST exclude both controls cleanly: [0..360], [600..1650], [1830..1950].
	Assert(caption.Length == 3, $"Expected 3 caption drag strips, got {caption.Length}");
	Assert(caption[0] == new RectInt32(0, 0, 360, 72), $"Unexpected caption[0]: {caption[0]}");
	Assert(caption[1] == new RectInt32(600, 0, 1050, 72), $"Unexpected caption[1]: {caption[1]}");
	Assert(caption[2] == new RectInt32(1830, 0, 120, 72), $"Unexpected caption[2]: {caption[2]}");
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

Check("A11y snapshot parser handles both Track 1 canonical & fallback formats", () =>
{
	string canonical = """{"version":1,"nodes":[{"id":11,"parent":10,"role":"button","name":"Classic / 经典","rect":[1180.5,8.0,112.0,28.0],"enabled":true,"focused":false,"selected":false,"expanded":false}]}""";
	var nodes1 = OdinControlPlane.ParseA11ySnapshot(Encoding.UTF8.GetBytes(canonical));
	Assert(nodes1.Count == 1 && nodes1[0].Id == 11 && nodes1[0].Role == "button" && nodes1[0].Name == "Classic / 经典", "Canonical parse failed");
	Assert(Math.Abs(nodes1[0].Rect.X - 1180.5f) < 0.01f && Math.Abs(nodes1[0].Rect.W - 112.0f) < 0.01f, "Canonical rect failed");

	string legacy = """{"v":1,"nodes":[{"id":2,"parent":1,"role":3,"label":"Composer","x":250,"y":800,"w":700,"h":60}]}""";
	var nodes2 = OdinControlPlane.ParseA11ySnapshot(Encoding.UTF8.GetBytes(legacy));
	Assert(nodes2.Count == 1 && nodes2[0].Id == 2 && nodes2[0].Role == "textInput" && nodes2[0].Name == "Composer", "Legacy parse failed");
});

// Optional live `pi_odin.dll` interop smoke test when DLL path is provided via PI_ODIN_DLL_DIR.
string? dllDir = Environment.GetEnvironmentVariable("PI_ODIN_DLL_DIR");
if (!string.IsNullOrWhiteSpace(dllDir) && File.Exists(Path.Combine(dllDir, "pi_odin.dll")))
{
	Check("Live C# <-> pi_odin.dll C ABI v1 headless round-trip", () =>
	{
		NativeLibrary.SetDllImportResolver(typeof(OdinNative).Assembly, (name, _, _) =>
			name == "pi_odin" ? NativeLibrary.Load(Path.Combine(dllDir, "pi_odin.dll")) : 0);

		Assert(OdinNative.pi_odin_abi_version() == 1u, "ABI version != 1");
		unsafe
		{
			var host = new OdinNative.PiOdinHost
			{
				StructSize = (uint)sizeof(OdinNative.PiOdinHost),
				RequestFrame = &TestCallbacks.NoopFrame,
				TitlebarControls = &TestCallbacks.NoopControls,
				Log = &TestCallbacks.NoopLog,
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
					// Inactive frame MUST return false (0% GPU in Classic mode).
					Assert(!OdinNative.pi_odin_view_frame(view, 0.016), "Inactive view_frame returned true");

					OdinNative.pi_odin_view_set_active(view, true);
					_ = OdinNative.pi_odin_view_frame(view, 0.032);
					nuint a11yBytes = OdinNative.pi_odin_view_a11y_snapshot(view, null, 0);
					Assert(a11yBytes > 0, "Expected non-empty a11y snapshot from live pi_odin.dll");

					OdinNative.pi_odin_view_set_active(view, false);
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
	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void NoopFrame(nint u, nint v) { }

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void NoopControls(nint u, nint v, OdinNative.PiOdinRect* r, nuint c) { }

	[UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
	public static void NoopLog(nint u, int lvl, OdinNative.PiOdinStr msg) { }
}
