// Pure, Native AOT compatible control-plane protocol parsing/encoding, non-client titlebar
// Caption/Passthrough region geometry math, and accessibility snapshot decoding (`docs/protocol.md` v1).
using System.Text;
using System.Text.Json;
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
					Text: root.TryGetProperty("material", out var m) && m.ValueKind == JsonValueKind.String ? m.GetString() : "mica"),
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
		double scale = cssToPhysicalScale > 0 ? cssToPhysicalScale : 1.0;
		var passthrough = new List<RectInt32>(controlRectsCss.Length);
		foreach (var r in controlRectsCss)
		{
			int x = (int)Math.Floor(r.X * scale);
			int y = (int)Math.Floor(r.Y * scale);
			int right = (int)Math.Ceiling((r.X + r.W) * scale);
			int bottom = (int)Math.Ceiling((r.Y + r.H) * scale);
			if (right > x && bottom > y)
				passthrough.Add(new RectInt32(x, y, right - x, bottom - y));
		}

		if (titlebarPx.Width <= 0 || titlebarPx.Height <= 0)
			return ([.. passthrough], []);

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
