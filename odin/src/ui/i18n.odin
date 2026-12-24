package pi_odin_ui

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:time"
import "core:time/datetime"
import "core:time/timezone"
import "core:unicode/utf8"

// Compile-time embedded bilingual UI string catalog (`docs/i18n-tokens.json`).
// Parsed once at shell initialization; runtime lookups index directly by `I18n_Key` enum.

I18N_TOKENS_JSON :: #load("../../../docs/i18n-tokens.json", string)

Locale :: enum u8 {
	En = 0,
	Zh_Hans,
}

Language_Pref :: enum u8 {
	System = 0,
	Zh_Hans,
	En,
}

I18n_Arg :: struct {
	key:   string,
	value: string,
}

// Compile-time checked UI text keys. Only keys referenced by Odin code are listed here;
// C1-C4 append their own keys as they migrate each board.
I18n_Key :: enum u16 {
	// common.*
	Common_Undo,
	Common_Retry,
	Common_Archive,

	// classic.*
	Classic_Open,
	Classic_View,
	Classic_Fallback_Title,
	Classic_Fallback_Body,
	Classic_Custom_Route,

	// window.*
	Window_App_Title,
	Window_Titlebar,
	Window_Workspace_Content,
	Window_Key_Conflicts_One,
	Window_Key_Conflicts_Other,

	// rail.*
	Rail_A11y_Label,
	Rail_New,
	Rail_New_Session,
	Rail_Pinned,
	Rail_Projects,
	Rail_Sessions,
	Rail_Collapse,
	Rail_Expand,
	Rail_Inbox_Unread_One,
	Rail_Inbox_Unread_Other,
	Rail_Empty_Sessions,
	Rail_Waiting_Connection,
	Rail_Toggle_Things,
	Rail_Open_Settings,
	Rail_Open_Home,

	// tab.*
	Tab_Add_View,
	Tab_Close_Tab,
	Tab_Close_View,

	// palette.*
	Palette_Search_Label,

	// start.*
	Start_Work_On,
	Start_Work_Without_Project,
	Start_No_Project,
	Start_Creating_Session,
	Start_Composer_Placeholder,

	// composer.*
	Composer_Send,
	Composer_Mode_Steer,
	Composer_Mode_Steer_Desc,
	Composer_Mode_Follow_Up,
	Composer_Mode_Follow_Up_Desc,
	Composer_Mode_Chat,
	Composer_Mode_Chat_Desc,

	// inbox.*
	Inbox_Title,
	Inbox_Decline_Pending,
	Inbox_Declining,
	Inbox_Declined,
	Inbox_Decline_Failed,
	Inbox_Not_Sent,

	// status.*
	Status_Operation_Failed,
	Status_Theme_Changed,
	Status_Backdrop_Changed,
	Status_Model_Changed,
	Status_Thinking_Changed,
	Status_Not_Connected,
}

I18N_KEY_NAMES := [I18n_Key]string{
	.Common_Undo                 = "common.undo",
	.Common_Retry                = "common.retry",
	.Common_Archive              = "common.archive",

	.Classic_Open                = "classic.open",
	.Classic_View                = "classic.view",
	.Classic_Fallback_Title      = "classic.fallback_title",
	.Classic_Fallback_Body       = "classic.fallback_body",
	.Classic_Custom_Route        = "classic.custom_route",

	.Window_App_Title            = "window.app_title",
	.Window_Titlebar             = "window.titlebar",
	.Window_Workspace_Content    = "window.workspace_content",
	.Window_Key_Conflicts_One    = "window.key_conflicts.one",
	.Window_Key_Conflicts_Other  = "window.key_conflicts.other",

	.Rail_A11y_Label             = "rail.a11y_label",
	.Rail_New                    = "rail.new",
	.Rail_New_Session            = "rail.new_session",
	.Rail_Pinned                 = "rail.pinned",
	.Rail_Projects               = "rail.projects",
	.Rail_Sessions               = "rail.sessions",
	.Rail_Collapse               = "rail.collapse",
	.Rail_Expand                 = "rail.expand",
	.Rail_Inbox_Unread_One       = "rail.inbox_unread.one",
	.Rail_Inbox_Unread_Other     = "rail.inbox_unread.other",
	.Rail_Empty_Sessions         = "rail.empty_sessions",
	.Rail_Waiting_Connection     = "rail.waiting_connection",
	.Rail_Toggle_Things          = "rail.toggle_things",
	.Rail_Open_Settings          = "rail.open_settings",
	.Rail_Open_Home              = "rail.open_home",

	.Tab_Add_View                = "tab.add_view",
	.Tab_Close_Tab               = "tab.close_tab",
	.Tab_Close_View              = "tab.close_view",

	.Palette_Search_Label        = "palette.search_label",

	.Start_Work_On               = "start.work_on",
	.Start_Work_Without_Project  = "start.work_without_project",
	.Start_No_Project            = "start.no_project",
	.Start_Creating_Session      = "start.creating_session",
	.Start_Composer_Placeholder  = "start.composer_placeholder",

	.Composer_Send               = "composer.send",
	.Composer_Mode_Steer         = "composer.mode.steer",
	.Composer_Mode_Steer_Desc    = "composer.mode.steer_desc",
	.Composer_Mode_Follow_Up     = "composer.mode.follow_up",
	.Composer_Mode_Follow_Up_Desc = "composer.mode.follow_up_desc",
	.Composer_Mode_Chat          = "composer.mode.chat",
	.Composer_Mode_Chat_Desc     = "composer.mode.chat_desc",

	.Inbox_Title                 = "inbox.title",
	.Inbox_Decline_Pending       = "inbox.decline_pending",
	.Inbox_Declining             = "inbox.declining",
	.Inbox_Declined              = "inbox.declined",
	.Inbox_Decline_Failed        = "inbox.decline_failed",
	.Inbox_Not_Sent              = "inbox.not_sent",

	.Status_Operation_Failed     = "status.operation_failed",
	.Status_Theme_Changed        = "status.theme_changed",
	.Status_Backdrop_Changed     = "status.backdrop_changed",
	.Status_Model_Changed        = "status.model_changed",
	.Status_Thinking_Changed     = "status.thinking_changed",
	.Status_Not_Connected        = "status.not_connected",
}

I18n_State :: struct {
	pref:        Language_Pref,
	locale:      Locale,
	fallback:    Locale,
	pseudo_mode: bool,
	entries:     [I18n_Key][Locale]string,
}

i18n_init :: proc(state: ^I18n_State) {
	state.pref = .System
	state.fallback = .En
	state.pseudo_mode = false

	val, err := json.parse_string(I18N_TOKENS_JSON)
	if err == .None {
		defer json.destroy_value(val)
		if root, is_root := val.(json.Object); is_root {
			if meta_v, has_meta := root["meta"]; has_meta {
				if meta_obj, is_meta := meta_v.(json.Object); is_meta {
					if fb_v, has_fb := meta_obj["fallback"]; has_fb {
						if fb_s, is_s := fb_v.(json.String); is_s {
							state.fallback = parse_locale_tag(string(fb_s))
						}
					}
				}
			}

			if tokens_v, has_tokens := root["tokens"]; has_tokens {
				if tokens_obj, is_tokens := tokens_v.(json.Object); is_tokens {
					for key in I18n_Key {
						name := I18N_KEY_NAMES[key]
						entry_v, has_entry := tokens_obj[name]
						if !has_entry do continue
						entry_obj, is_entry := entry_v.(json.Object)
						if !is_entry do continue

						if en_v, has_en := entry_obj["en"]; has_en {
							if s, is_s := en_v.(json.String); is_s && len(s) > 0 {
								state.entries[key][.En] = strings.clone(string(s))
							}
						}
						if zh_v, has_zh := entry_obj["zh-Hans"]; has_zh {
							if s, is_s := zh_v.(json.String); is_s && len(s) > 0 {
								state.entries[key][.Zh_Hans] = strings.clone(string(s))
							}
						}
					}
				}
			}
		}
	}

	i18n_set_pref(state, .System)
}

i18n_destroy :: proc(state: ^I18n_State) {
	for key in I18n_Key {
		for loc in Locale {
			if len(state.entries[key][loc]) > 0 {
				delete(state.entries[key][loc])
				state.entries[key][loc] = ""
			}
		}
	}
}

i18n_set_pref :: proc(state: ^I18n_State, pref: Language_Pref) {
	state.pref = pref
	switch pref {
	case .System:
		langs := detect_system_preferred_languages(context.temp_allocator)
		state.locale = resolve_preferred_locale(langs)
	case .Zh_Hans:
		state.locale = .Zh_Hans
	case .En:
		state.locale = .En
	}
}

i18n_set_pseudo_locale :: proc(state: ^I18n_State, enabled: bool) {
	state.pseudo_mode = enabled
}

// Pure language selection rule: pick the first supported language in preference order
// (`zh*` -> Simplified Chinese, `en*` -> English; fallback to English when none matches).
resolve_preferred_locale :: proc(preferred_langs: []string) -> Locale {
	for raw in preferred_langs {
		tag := strings.trim_space(raw)
		if len(tag) == 0 do continue
		lower := strings.to_lower(tag, context.temp_allocator)
		if lower == "zh" || strings.has_prefix(lower, "zh-") || strings.has_prefix(lower, "zh_") {
			return .Zh_Hans
		}
		if lower == "en" || strings.has_prefix(lower, "en-") || strings.has_prefix(lower, "en_") {
			return .En
		}
	}
	return .En
}

@(private)
parse_locale_tag :: proc(tag: string) -> Locale {
	if tag == "zh-Hans" || strings.has_prefix(tag, "zh") {
		return .Zh_Hans
	}
	return .En
}

// Direct O(1) lookup by enum index without allocating; falls back to `meta.fallback` if missing.
i18n_raw :: proc(state: ^I18n_State, key: I18n_Key) -> string {
	s := state.entries[key][state.locale]
	if len(s) > 0 do return s
	fb := state.entries[key][state.fallback]
	if len(fb) > 0 do return fb
	return I18N_KEY_NAMES[key]
}

i18n_tr :: proc(state: ^I18n_State, key: I18n_Key, allocator := context.temp_allocator) -> string {
	raw := i18n_raw(state, key)
	if state.pseudo_mode {
		return fmt.aprintf("⟦%s⟧", raw, allocator = allocator)
	}
	return raw
}

i18n_tr_fmt :: proc(state: ^I18n_State, key: I18n_Key, args: []I18n_Arg, allocator := context.temp_allocator) -> string {
	formatted := i18n_format_template(i18n_raw(state, key), args, allocator)
	if state.pseudo_mode {
		return fmt.aprintf("⟦%s⟧", formatted, allocator = allocator)
	}
	return formatted
}

i18n_tr_count :: proc(state: ^I18n_State, one_key, other_key: I18n_Key, count: int, allocator := context.temp_allocator) -> string {
	key := count == 1 ? one_key : other_key
	count_str := fmt.tprintf("%d", count)
	return i18n_tr_fmt(state, key, {{key = "count", value = count_str}}, allocator)
}

// Pure placeholder substitution with Han-adjacent space collapsing:
// The catalog keeps a single ASCII space between Chinese text and `{placeholder}`; when the
// substituted value starts or ends with a Han character touching Chinese text, that space is dropped.
i18n_format_template :: proc(tmpl: string, args: []I18n_Arg, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)

	i := 0
	for i < len(tmpl) {
		if tmpl[i] == '{' {
			close_rel := strings.index_byte(tmpl[i + 1:], '}')
			if close_rel > 0 {
				name := tmpl[i + 1 : i + 1 + close_rel]
				val := ""
				found := false
				for a in args {
					if a.key == name {
						val = a.value
						found = true
						break
					}
				}
				if found {
					// Drop space before `{name}` if Han precedes the space and `val` starts with Han.
					if len(val) > 0 {
						first_r, _ := utf8.decode_rune_in_string(val)
						if is_han_rune(first_r) && builder_ends_with_han_space(&b) {
							pop(&b.buf)
						}
					}

					strings.write_string(&b, val)
					after := i + 1 + close_rel + 1

					// Drop space after `}` if `val` ends with Han and Han follows the space.
					if len(val) > 0 && after < len(tmpl) && tmpl[after] == ' ' {
						last_r, _ := utf8.decode_last_rune_in_string(val)
						if is_han_rune(last_r) && after + 1 < len(tmpl) {
							next_r, _ := utf8.decode_rune_in_string(tmpl[after + 1:])
							if is_han_rune(next_r) {
								after += 1
							}
						}
					}

					i = after
					continue
				}
			}
		}
		strings.write_byte(&b, tmpl[i])
		i += 1
	}

	return strings.to_string(b)
}

@(private)
builder_ends_with_han_space :: proc(b: ^strings.Builder) -> bool {
	if len(b.buf) < 2 || b.buf[len(b.buf) - 1] != ' ' {
		return false
	}
	prev_r, _ := utf8.decode_last_rune(b.buf[:len(b.buf) - 1])
	return is_han_rune(prev_r)
}

is_han_rune :: proc(r: rune) -> bool {
	if r >= 0x4E00 && r <= 0x9FFF do return true // CJK Unified Ideographs
	if r >= 0x3400 && r <= 0x4DBF do return true // CJK Unified Ideographs Extension A
	if r >= 0xF900 && r <= 0xFAFF do return true // CJK Compatibility Ideographs
	if r >= 0x20000 && r <= 0x2EBEF do return true // CJK Unified Ideographs Extensions B-F
	return false
}

// ============================================================================
// Pure Timestamp Formatting (`HH:MM` on the same local day, otherwise `MM-DD`)
// ============================================================================

// Formats a Unix millisecond timestamp in the given timezone.
// Returns "" when `ts_ms <= 0` (unknown timestamp) or `tz == nil` (never fakes UTC or 1970).
format_timestamp_ms :: proc(ts_ms: i64, now_utc: time.Time, tz: ^datetime.TZ_Region, allocator := context.temp_allocator) -> string {
	if ts_ms <= 0 || tz == nil {
		return ""
	}
	sec := ts_ms / 1000
	rem_ms := ts_ms % 1000
	ts_utc := time.unix(sec, rem_ms * 1_000_000)

	ts_dt, ok1 := time.time_to_datetime(ts_utc)
	now_dt, ok2 := time.time_to_datetime(now_utc)
	if !ok1 || !ok2 {
		return ""
	}

	ts_local, lok1 := timezone.datetime_to_tz(ts_dt, tz)
	now_local, lok2 := timezone.datetime_to_tz(now_dt, tz)
	if !lok1 || !lok2 {
		return ""
	}

	if ts_local.date.year == now_local.date.year &&
	   ts_local.date.month == now_local.date.month &&
	   ts_local.date.day == now_local.date.day {
		return fmt.aprintf("%02d:%02d", ts_local.time.hour, ts_local.time.minute, allocator = allocator)
	}
	return fmt.aprintf("%02d-%02d", ts_local.date.month, ts_local.date.day, allocator = allocator)
}
