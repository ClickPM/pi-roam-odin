// Pure, Native AOT compatible control-plane protocol parsing/encoding, non-client titlebar
// Caption/Passthrough region geometry math, and accessibility snapshot decoding (`docs/protocol.md` v1).
using System.Text;
using System.Text.Json;
using System.Threading;
using Windows.Graphics;

namespace Pi;

readonly record struct OdinCssRect(float X, float Y, float W, float H);

readonly record struct OdinA11yNode(
	ulong Id,
	ulong Parent,
	string Role,
	string Name,
	string Value,
	OdinCssRect Rect,
	bool Enabled,
	bool Focused,
	bool Selected,
	bool Expanded);

enum OdinPageCommandKind
{
	Unknown = 0,
	Navigate = 1,
	Toggle = 2,
	Fallback = 3,
	Backdrop = 4,
	Wakeup = 5,
	Theme = 6,
}

readonly record struct OdinPageCommand(
	OdinPageCommandKind Kind,
	string? Text = null,
	bool Flag = false,
	double Number = 0);

enum ProbeMessageKind
{
	Ignore = 0,
	Live = 1,
	Route = 2,
	Areas = 3,
	Theme = 4,
	Ticket = 5,
	Toggle = 6,
	Painted = 7,
}

readonly record struct ProbeMessage(ProbeMessageKind Kind, string RawJson, string? TicketUrl = null, bool? DarkTheme = null);

static class OdinControlPlane
{
	// Matches upstream `TitleBarHeightOption.Tall` (`48dp` in `WinShell.dc.html`).
	public const double DefaultWindowsTitlebarHeightDip = 48.0;

	public static double ResolveTitlebarHeightCss(double? safeAreaHeightDip, double textScale)
	{
		double scale = textScale > 0.0 ? textScale : 1.0;
		return (safeAreaHeightDip ?? DefaultWindowsTitlebarHeightDip) / scale;
	}

	/// <summary>
	/// Parses a `CoreWebView2.WebMessageReceived` JSON payload, accepting ONLY envelopes tagged with
	/// `"ch": "pi-odin"` so upstream `Pi.Core/HostBridge.cs` (`kind`/`version`) messages never collide.
	/// </summary>
	public static ProbeMessage ParseWebMessage(string json)
	{
		if (string.IsNullOrWhiteSpace(json)) return new ProbeMessage(ProbeMessageKind.Ignore, "");
		try
		{
			using var doc = JsonDocument.Parse(json);
			var root = doc.RootElement;
			if (root.ValueKind != JsonValueKind.Object) return new ProbeMessage(ProbeMessageKind.Ignore, "");
			if (!root.TryGetProperty("ch", out var ch) || ch.ValueKind != JsonValueKind.String || !ch.ValueEquals("pi-odin"))
				return new ProbeMessage(ProbeMessageKind.Ignore, "");
			if (!root.TryGetProperty("type", out var typeEl) || typeEl.ValueKind != JsonValueKind.String)
				return new ProbeMessage(ProbeMessageKind.Ignore, "");

			string? type = typeEl.GetString();
			return type switch
			{
				"live" => new ProbeMessage(ProbeMessageKind.Live, json),
				"route" => new ProbeMessage(ProbeMessageKind.Route, json),
				"areas" => new ProbeMessage(ProbeMessageKind.Areas, json),
				"theme" => new ProbeMessage(
					ProbeMessageKind.Theme,
					json,
					DarkTheme: root.TryGetProperty("resolved", out var res) && res.ValueKind == JsonValueKind.String
						? res.ValueEquals("dark")
						: null),
				"ticket" => new ProbeMessage(
					ProbeMessageKind.Ticket,
					json,
					TicketUrl: root.TryGetProperty("url", out var url) && url.ValueKind == JsonValueKind.String
						? url.GetString()
						: null),
				"toggle" => new ProbeMessage(ProbeMessageKind.Toggle, json),
				"painted" => new ProbeMessage(ProbeMessageKind.Painted, json),
				_ => new ProbeMessage(ProbeMessageKind.Ignore, ""),
			};
		}
		catch (JsonException)
		{
			return new ProbeMessage(ProbeMessageKind.Ignore, "");
		}
	}

	/// <summary>
	/// Parses a `host.page_send` JSON envelope emitted by Odin per `docs/protocol.md` §1.4.
	/// </summary>
	public static OdinPageCommand ParseOdinPageSend(string json)
	{
		if (string.IsNullOrWhiteSpace(json)) return new OdinPageCommand(OdinPageCommandKind.Unknown);
		try
		{
			using var doc = JsonDocument.Parse(json);
			var root = doc.RootElement;
			if (root.ValueKind != JsonValueKind.Object ||
				!root.TryGetProperty("type", out var typeEl) ||
				typeEl.ValueKind != JsonValueKind.String)
				return new OdinPageCommand(OdinPageCommandKind.Unknown);

			return typeEl.GetString() switch
			{
				"navigate" => new OdinPageCommand(
					OdinPageCommandKind.Navigate,
					Text: root.TryGetProperty("entry", out var e) && e.ValueKind == JsonValueKind.String ? e.GetString() : null,
					Flag: root.TryGetProperty("replace", out var r) && r.ValueKind == JsonValueKind.True),
				"toggle" => new OdinPageCommand(OdinPageCommandKind.Toggle),
				"fallback" => new OdinPageCommand(
					OdinPageCommandKind.Fallback,
					Text: root.TryGetProperty("reason", out var rs) && rs.ValueKind == JsonValueKind.String ? rs.GetString() : "incompatible"),
				"backdrop" => new OdinPageCommand(
					OdinPageCommandKind.Backdrop,
					Text: NormalizeBackdropMaterial(
						root.TryGetProperty("material", out var m) && m.ValueKind == JsonValueKind.String ? m.GetString() : "mica")),
				"theme" => ParseOdinThemeCommand(root),
				"wakeup" => new OdinPageCommand(
					OdinPageCommandKind.Wakeup,
					Number: root.TryGetProperty("delayMs", out var d) && d.ValueKind == JsonValueKind.Number && d.TryGetDouble(out double ms)
						? Math.Clamp(ms, 1.0, 60_000.0)
						: 16.0),
				_ => new OdinPageCommand(OdinPageCommandKind.Unknown),
			};
		}
		catch (JsonException)
		{
			return new OdinPageCommand(OdinPageCommandKind.Unknown);
		}
	}

	static OdinPageCommand ParseOdinThemeCommand(JsonElement root)
	{
		if (root.TryGetProperty("resolved", out var res) && res.ValueKind == JsonValueKind.String)
		{
			bool dark = !res.ValueEquals("light");
			return new OdinPageCommand(OdinPageCommandKind.Theme, Text: dark ? "dark" : "light", Flag: dark);
		}
		if (root.TryGetProperty("dark", out var d) && (d.ValueKind == JsonValueKind.True || d.ValueKind == JsonValueKind.False))
		{
			bool dark = d.ValueKind == JsonValueKind.True;
			return new OdinPageCommand(OdinPageCommandKind.Theme, Text: dark ? "dark" : "light", Flag: dark);
		}
		return new OdinPageCommand(OdinPageCommandKind.Unknown);
	}

	public static string NormalizeBackdropMaterial(string? material) =>
		material?.Trim().ToLowerInvariant() switch
		{
			"mica" => "mica",
			"mica-alt" or "base-alt" => "mica-alt",
			"mica-base" or "base" => "mica-base",
			"acrylic" or "vibrancy" => "acrylic",
			"none" or "solid" => "none",
			_ => "mica",
		};

	public static string BuildHostContextJson(bool dark, string backdrop) => WriteJson(w =>
	{
		w.WriteStartObject();
		w.WriteString("type", "host");
		w.WriteString("platform", "windows");
		w.WriteBoolean("dark", dark);
		w.WriteString("backdrop", backdrop);
		w.WriteEndObject();
	});

	public static string BuildEngineJson(bool remastered) => WriteJson(w =>
	{
		w.WriteStartObject();
		w.WriteString("type", "engine");
		w.WriteBoolean("remastered", remastered);
		w.WriteEndObject();
	});

	public static string BuildSimpleTypeJson(string type) => WriteJson(w =>
	{
		w.WriteStartObject();
		w.WriteString("type", type);
		w.WriteEndObject();
	});

	public static string BuildNavigateJson(string entry, bool replace) => WriteJson(w =>
	{
		w.WriteStartObject();
		w.WriteString("type", "navigate");
		w.WriteString("entry", entry);
		w.WriteBoolean("replace", replace);
		w.WriteEndObject();
	});

	public static string BuildMirrorJson(double titlebarHeightCss, ReadOnlySpan<OdinCssRect> rects)
	{
		using var ms = new MemoryStream();
		using (var w = new Utf8JsonWriter(ms))
		{
			w.WriteStartObject();
			w.WriteString("type", "mirror");
			w.WriteNumber("titlebarHeight", titlebarHeightCss);
			w.WriteStartArray("rects");
			foreach (var r in rects)
			{
				w.WriteStartObject();
				w.WriteNumber("x", r.X);
				w.WriteNumber("y", r.Y);
				w.WriteNumber("w", r.W);
				w.WriteNumber("h", r.H);
				w.WriteEndObject();
			}
			w.WriteEndArray();
			w.WriteEndObject();
		}
		return Encoding.UTF8.GetString(ms.ToArray());
	}

	public static string BuildAreasJson(
		double insetTop, double insetRight, double insetBottom, double insetLeft,
		double barX, double barY, double barW, double barH, double dpr) => WriteJson(w =>
	{
		w.WriteStartObject();
		w.WriteString("type", "areas");
		w.WriteStartArray("insets");
		w.WriteNumberValue(insetTop);
		w.WriteNumberValue(insetRight);
		w.WriteNumberValue(insetBottom);
		w.WriteNumberValue(insetLeft);
		w.WriteEndArray();
		w.WriteStartArray("titlebar");
		w.WriteNumberValue(barX);
		w.WriteNumberValue(barY);
		w.WriteNumberValue(barW);
		w.WriteNumberValue(barH);
		w.WriteEndArray();
		w.WriteNumber("dpr", dpr);
		w.WriteEndObject();
	});

	/// <summary>
	/// Converts Odin's CSS-px titlebar control rects into physical-pixel `RectInt32` passthrough rects
	/// and computes the remaining drag-caption strips (`titlebarPx \ controlRectsPx`) so Remastered
	/// windows stay draggable via `InputNonClientPointerSource` even while `WebView2` is Collapsed.
	/// </summary>
	public static (RectInt32[] Passthrough, RectInt32[] Caption) ComputeTitlebarRegions(
		RectInt32 titlebarPx,
		ReadOnlySpan<OdinCssRect> controlRectsCss,
		double cssToPhysicalScale)
	{
		if (titlebarPx.Width <= 0 || titlebarPx.Height <= 0)
			return ([], []);

		double scale = cssToPhysicalScale > 0 && double.IsFinite(cssToPhysicalScale) ? cssToPhysicalScale : 1.0;
		var passthrough = new List<RectInt32>(controlRectsCss.Length);
		foreach (var r in controlRectsCss)
		{
			if (!float.IsFinite(r.X) || !float.IsFinite(r.Y) || !float.IsFinite(r.W) || !float.IsFinite(r.H))
				continue;
			if (r.W <= 0f || r.H <= 0f)
				continue;
			int x = Math.Max(0, (int)Math.Floor(r.X * scale));
			int y = Math.Max(0, (int)Math.Floor(r.Y * scale));
			int right = (int)Math.Ceiling((r.X + r.W) * scale);
			int bottom = (int)Math.Ceiling((r.Y + r.H) * scale);
			if (right > x && bottom > y)
				passthrough.Add(new RectInt32(x, y, right - x, bottom - y));
		}

		// Subtract horizontal projections of controls intersecting the titlebar band.
		int barLeft = titlebarPx.X;
		int barRight = titlebarPx.X + titlebarPx.Width;
		int barTop = titlebarPx.Y;
		int barBottom = titlebarPx.Y + titlebarPx.Height;

		var blocked = new List<(int Start, int End)>(passthrough.Count);
		foreach (var p in passthrough)
		{
			if (p.Y >= barBottom || p.Y + p.Height <= barTop) continue;
			int s = Math.Max(barLeft, p.X);
			int e = Math.Min(barRight, p.X + p.Width);
			if (e > s) blocked.Add((s, e));
		}

		if (blocked.Count == 0)
			return ([.. passthrough], [titlebarPx]);

		blocked.Sort((a, b) => a.Start != b.Start ? a.Start.CompareTo(b.Start) : a.End.CompareTo(b.End));

		var caption = new List<RectInt32>();
		int cursor = barLeft;
		foreach (var (start, end) in blocked)
		{
			if (start > cursor)
				caption.Add(new RectInt32(cursor, barTop, start - cursor, titlebarPx.Height));
			if (end > cursor) cursor = end;
		}
		if (cursor < barRight)
			caption.Add(new RectInt32(cursor, barTop, barRight - cursor, titlebarPx.Height));

		return ([.. passthrough], [.. caption]);
	}

	/// <summary>
	/// Resolves a ticket URL (absolute `ws://`/`wss://` or relative `/x/clickpm.odin/stream?...`)
	/// against the page's current origin and rejects cross-origin targets.
	/// </summary>
	public static Uri? ResolveTicketUri(string? ticketUrl, Uri? pageOrigin)
	{
		if (string.IsNullOrWhiteSpace(ticketUrl)) return null;
		Uri? resolved;
		if (Uri.TryCreate(ticketUrl, UriKind.Absolute, out var absolute))
		{
			resolved = absolute;
		}
		else if (pageOrigin is not null && Uri.TryCreate(pageOrigin, ticketUrl, out var combined))
		{
			resolved = combined;
		}
		else
		{
			return null;
		}

		string scheme = resolved.Scheme.ToLowerInvariant() switch
		{
			"http" => "ws",
			"https" => "wss",
			"ws" => "ws",
			"wss" => "wss",
			_ => "",
		};
		if (scheme.Length == 0) return null;

		var builder = new UriBuilder(resolved) { Scheme = scheme };
		var wsUri = builder.Uri;

		if (pageOrigin is not null)
		{
			string expectedScheme = pageOrigin.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase) ? "wss" : "ws";
			if (!wsUri.Scheme.Equals(expectedScheme, StringComparison.OrdinalIgnoreCase) ||
				!wsUri.Host.Equals(pageOrigin.Host, StringComparison.OrdinalIgnoreCase) ||
				wsUri.Port != pageOrigin.Port)
				return null;
		}
		return wsUri;
	}

	/// <summary>
	/// Parses `pi_odin_view_a11y_snapshot` JSON, tolerating both canonical Track 1
	/// (`version`/`name`/`rect:[x,y,w,h]`) and legacy (`v`/`label`/`x,y,w,h`) fields.
	/// </summary>
	public static List<OdinA11yNode> ParseA11ySnapshot(ReadOnlySpan<byte> utf8)
	{
		var result = new List<OdinA11yNode>();
		if (utf8.IsEmpty) return result;
		try
		{
			var reader = new Utf8JsonReader(utf8);
			using var doc = JsonDocument.ParseValue(ref reader);
			var root = doc.RootElement;
			if (root.ValueKind != JsonValueKind.Object ||
				!root.TryGetProperty("nodes", out var nodes) ||
				nodes.ValueKind != JsonValueKind.Array)
				return result;

			foreach (var item in nodes.EnumerateArray())
			{
				if (item.ValueKind != JsonValueKind.Object) continue;
				ulong id = ReadU64(item, "id");
				if (id == 0) continue;
				ulong parent = ReadU64(item, "parent");
				string role = ReadRole(item);
				string name = ReadStr(item, "name") ?? ReadStr(item, "label") ?? "";
				string value = ReadStr(item, "value") ?? "";
				OdinCssRect rect = ReadRect(item);
				bool enabled = ReadBool(item, "enabled", fallback: true);
				bool focused = ReadBool(item, "focused", fallback: false);
				bool selected = ReadBool(item, "selected", fallback: false);
				bool expanded = ReadBool(item, "expanded", fallback: false);
				result.Add(new OdinA11yNode(id, parent, role, name, value, rect, enabled, focused, selected, expanded));
			}
		}
		catch (JsonException)
		{
			result.Clear();
		}
		return result;
	}

	static ulong ReadU64(JsonElement obj, string prop) =>
		obj.TryGetProperty(prop, out var el) && el.ValueKind == JsonValueKind.Number && el.TryGetUInt64(out ulong v) ? v : 0;

	static string? ReadStr(JsonElement obj, string prop) =>
		obj.TryGetProperty(prop, out var el) && el.ValueKind == JsonValueKind.String ? el.GetString() : null;

	static bool ReadBool(JsonElement obj, string prop, bool fallback) =>
		obj.TryGetProperty(prop, out var el)
			? el.ValueKind == JsonValueKind.True || (el.ValueKind != JsonValueKind.False && fallback)
			: fallback;

	static string ReadRole(JsonElement obj)
	{
		if (!obj.TryGetProperty("role", out var el)) return "group";
		if (el.ValueKind == JsonValueKind.String) return el.GetString() ?? "group";
		if (el.ValueKind == JsonValueKind.Number && el.TryGetInt32(out int num))
		{
			return num switch
			{
				2 => "button",
				3 => "textInput",
				4 => "list",
				5 => "listItem",
				6 => "staticText",
				7 => "window",
				8 => "menu",
				9 => "menuItem",
				10 => "dialog",
				_ => "group",
			};
		}
		return "group";
	}

	static OdinCssRect ReadRect(JsonElement obj)
	{
		if (obj.TryGetProperty("rect", out var rectArr) && rectArr.ValueKind == JsonValueKind.Array && rectArr.GetArrayLength() >= 4)
		{
			return new OdinCssRect(
				ReadF32(rectArr[0]),
				ReadF32(rectArr[1]),
				ReadF32(rectArr[2]),
				ReadF32(rectArr[3]));
		}
		return new OdinCssRect(
			obj.TryGetProperty("x", out var x) ? ReadF32(x) : 0,
			obj.TryGetProperty("y", out var y) ? ReadF32(y) : 0,
			obj.TryGetProperty("w", out var w) ? ReadF32(w) : 0,
			obj.TryGetProperty("h", out var h) ? ReadF32(h) : 0);
	}

	static float ReadF32(JsonElement el) =>
		el.ValueKind == JsonValueKind.Number && el.TryGetSingle(out float v) && float.IsFinite(v) ? v : 0;

	static string WriteJson(Action<Utf8JsonWriter> write)
	{
		using var ms = new MemoryStream();
		using (var writer = new Utf8JsonWriter(ms)) write(writer);
		return Encoding.UTF8.GetString(ms.ToArray());
	}
}

/// <summary>
/// Pure multi-click detection state machine (single = 1, double = 2, triple = 3) matching Windows
/// `GetDoubleClickTime()` and system double-click radius (`SM_CXDOUBLECLK` / `SM_CYDOUBLECLK`).
/// </summary>
sealed class OdinClickTracker
{
	int lastButton;
	double lastX;
	double lastY;
	double lastTimestampSec = double.NegativeInfinity;
	uint clickCount;

	public uint RecordPress(
		int button,
		double x,
		double y,
		double timestampSec,
		double maxIntervalSec,
		double maxRadiusX,
		double maxRadiusY)
	{
		if (button <= 0) return 0u;

		double dt = timestampSec - lastTimestampSec;
		double rx = Math.Max(0.0, maxRadiusX);
		double ry = Math.Max(0.0, maxRadiusY);
		bool withinTime = dt >= 0.0 && dt <= Math.Max(0.0, maxIntervalSec);
		bool withinRadius = Math.Abs(x - lastX) <= rx && Math.Abs(y - lastY) <= ry;

		if (button == lastButton && withinTime && withinRadius)
			clickCount = clickCount >= 3u ? 1u : clickCount + 1u;
		else
			clickCount = 1u;

		lastButton = button;
		lastX = x;
		lastY = y;
		lastTimestampSec = timestampSec;
		return clickCount;
	}

	public void Reset()
	{
		lastButton = 0;
		lastX = 0;
		lastY = 0;
		lastTimestampSec = double.NegativeInfinity;
		clickCount = 0;
	}
}

/// <summary>
/// Classifies mouse-wheel vs precision-trackpad smooth scroll events (`PointerType = 0` vs `3`)
/// and converts Win32 `WHEEL_DELTA` increments into CSS-pixel scroll deltas.
/// </summary>
sealed class OdinWheelTracker
{
	public const int WheelDetent = 120;
	public const float PixelsPerDetent = 48f;
	public const double TrackpadGestureHoldSec = 0.25;

	double lastSmoothSec = double.NegativeInfinity;

	public (int PointerType, float Dx, float Dy) ClassifyAndCompute(
		int wheelDelta,
		bool isHorizontal,
		double timestampSec,
		bool shiftHeld = false)
	{
		if (wheelDelta == 0) return (0, 0f, 0f);

		bool isFractional = Math.Abs(wheelDelta) % WheelDetent != 0;
		double sinceSmooth = timestampSec - lastSmoothSec;
		bool inSmoothGesture = sinceSmooth >= 0.0 && sinceSmooth <= TrackpadGestureHoldSec;
		bool isTrackpad = isFractional || inSmoothGesture;
		if (isFractional) lastSmoothSec = timestampSec;

		int pointerType = isTrackpad ? 3 : 0;
		float magnitude = (wheelDelta / (float)WheelDetent) * PixelsPerDetent;

		if (isHorizontal)
			return (pointerType, magnitude, 0f);
		if (shiftHeld && !isTrackpad)
			return (pointerType, -magnitude, 0f);
		return (pointerType, 0f, -magnitude);
	}

	public void Reset()
	{
		lastSmoothSec = double.NegativeInfinity;
	}
}

/// <summary>
/// Pure Win32 VirtualKey classification ensuring WinUI focus traversal never steals navigation or
/// shortcut keys from `OdinFocusHost`, and identifying paste shortcuts for synchronous clipboard refresh.
/// </summary>
static class OdinKeyForwarding
{
	public const uint ModShift = 1u;
	public const uint ModCtrl = 2u;
	public const uint ModAlt = 4u;
	public const uint ModMeta = 8u;
	public const uint VkProcessKey = 0xE5u;
	public const uint ToUnicodeNoStateChange = 0x4u;

	/// <summary>
	/// On Windows, AltGr is reported as Ctrl+Alt. When both Ctrl and Alt are held and the active
	/// keyboard layout translates the key to a visible character (or dead key), strip Ctrl and Alt
	/// so Odin treats it as character input instead of a Ctrl+Alt shortcut (e.g. Polish ń/ć, German @).
	/// </summary>
	public static uint StripAltGrModifiers(uint modifiers, int toUnicodeResult, ReadOnlySpan<char> translated)
	{
		bool hasCtrlAlt = (modifiers & (ModCtrl | ModAlt)) == (ModCtrl | ModAlt);
		if (!hasCtrlAlt) return modifiers;

		if (toUnicodeResult < 0)
			return modifiers & ~(ModCtrl | ModAlt);

		if (toUnicodeResult > 0)
		{
			int count = Math.Min(toUnicodeResult, translated.Length);
			for (int i = 0; i < count; i++)
			{
				char ch = translated[i];
				if (ch >= 0x20 && ch != 0x7F && !char.IsControl(ch))
					return modifiers & ~(ModCtrl | ModAlt);
			}
		}

		return modifiers;
	}

	public static bool IsPasteShortcut(uint vk, uint modifiers)
	{
		bool primary = (modifiers & (ModCtrl | ModMeta)) != 0 && (modifiers & ModAlt) == 0;
		if (primary && vk == 0x56u) return true; // Ctrl+V / Meta+V
		bool shiftOnly = (modifiers & ModShift) != 0 && (modifiers & (ModCtrl | ModAlt | ModMeta)) == 0;
		return shiftOnly && vk == 0x2Du; // Shift+Insert
	}

	public static bool IsProtectedNavigationOrShortcut(uint vk, uint modifiers)
	{
		if (vk == VkProcessKey) return false;

		// Navigation / editing keys that WinUI FocusManager or parent containers may steal.
		switch (vk)
		{
			case 0x08u: // Backspace
			case 0x09u: // Tab / Shift+Tab
			case 0x0Du: // Enter
			case 0x1Bu: // Escape
			case 0x21u: // PageUp
			case 0x22u: // PageDown
			case 0x23u: // End
			case 0x24u: // Home
			case 0x25u: // Left
			case 0x26u: // Up
			case 0x27u: // Right
			case 0x28u: // Down
			case 0x2Du: // Insert
			case 0x2Eu: // Delete
				return true;
		}

		// Primary-modifier shortcuts (`Ctrl+K/N/B/W/C/V/X/A/Z/Y/F/T`).
		bool primary = (modifiers & (ModCtrl | ModMeta)) != 0 && (modifiers & ModAlt) == 0;
		if (!primary) return false;

		return vk is 0x41u // A
			or 0x42u       // B
			or 0x43u       // C
			or 0x46u       // F
			or 0x4Bu       // K
			or 0x4Eu       // N
			or 0x54u       // T
			or 0x56u       // V
			or 0x57u       // W
			or 0x58u       // X
			or 0x59u       // Y
			or 0x5Au;      // Z
	}
}

/// <summary>
/// Reassembles UTF-16 surrogate pairs delivered one `char` at a time by WinUI 3
/// `UIElement.CharacterReceived` (e.g. Windows emoji panel, CJK Extension B) into valid UTF-16
/// strings before UTF-8 conversion, discarding control characters and unpaired surrogates.
/// </summary>
sealed class OdinSurrogateAccumulator
{
	char pendingHighSurrogate;

	public string? Feed(char ch)
	{
		if (char.IsHighSurrogate(ch))
		{
			pendingHighSurrogate = ch;
			return null;
		}
		if (char.IsLowSurrogate(ch))
		{
			if (pendingHighSurrogate == '\0')
				return null;
			char high = pendingHighSurrogate;
			pendingHighSurrogate = '\0';
			ReadOnlySpan<char> pair = [high, ch];
			return new string(pair);
		}
		pendingHighSurrogate = '\0';
		if (ch < 0x20 || ch == 0x7F)
			return null;
		return ch.ToString();
	}

	public void Reset()
	{
		pendingHighSurrogate = '\0';
	}
}

/// <summary>
/// Tracks pending asynchronous (`ime_cancel` callback -> UI dispatcher) and synchronous IME
/// cancel operations so `WM_IME_*` composition and commit messages arriving during the handoff
/// are discarded instead of leaking into the newly focused input (S6-B B3).
/// </summary>
sealed class OdinImeCancelGate
{
	int pendingAsyncCancels;
	bool cancelingNow;

	public bool IsCancelingNow => cancelingNow;

	public bool ShouldSuppress => Volatile.Read(ref pendingAsyncCancels) > 0 || cancelingNow;

	public void RequestAsyncCancel()
	{
		Interlocked.Increment(ref pendingAsyncCancels);
	}

	public void AbandonAsyncCancel()
	{
		int next = Interlocked.Decrement(ref pendingAsyncCancels);
		if (next < 0)
			Interlocked.CompareExchange(ref pendingAsyncCancels, 0, next);
	}

	public bool BeginQueuedCancel()
	{
		if (Volatile.Read(ref pendingAsyncCancels) <= 0)
			return false;
		cancelingNow = true;
		return true;
	}

	public void EndQueuedCancel()
	{
		cancelingNow = false;
		AbandonAsyncCancel();
	}

	public void BeginSynchronousCancel()
	{
		cancelingNow = true;
	}

	public void EndSynchronousCancel()
	{
		cancelingNow = false;
	}

	public void Reset()
	{
		Interlocked.Exchange(ref pendingAsyncCancels, 0);
		cancelingNow = false;
	}
}
