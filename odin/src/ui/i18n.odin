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
	Common_Cancel,
	Common_Close,
	Common_Done,
	Common_Edit,
	Common_Cut,
	Common_Copy,
	Common_Copied,
	Common_Paste,
	Common_Quote,
	Common_Undo,
	Common_Retry,
	Common_Refresh,
	Common_Search,
	Common_Open,
	Common_View,
	Common_Archive,
	Common_Rename,
	Common_Submit,
	Common_Decline,
	Common_Share,
	Common_Collapse,
	Common_Expand,
	Common_Select,
	Common_Global,
	Common_Coding,
	Common_Session,
	Common_Thinking_Level,
	Common_Branch,
	Common_Size,
	Common_Owner,
	Common_Enabled,
	Common_Disabled,
	Common_Always_On,
	Common_Off,
	Common_This_Device,
	Common_Light,
	Common_Dark,
	Common_Level_Minimal,
	Common_Level_Low,
	Common_Level_Medium,
	Common_Level_High,
	Common_Level_Xhigh,
	Common_Level_Max,
	Common_Details,
	Common_Loading,
	Common_Unavailable,
	Common_Count_Items_One,
	Common_Count_Items_Other,
	Common_Time_Just_Now,
	Common_Time_Yesterday,
	Common_Time_Minutes_Ago,
	Common_Time_Hours_Ago,
	Common_Time_Days_Ago,
	Common_Time_Ms,
	Common_Time_Seconds,

	// classic.*
	Classic_Open,
	Classic_Handle,
	Classic_View,
	Classic_Fallback_Title,
	Classic_Fallback_Body,
	Classic_Custom_Route,
	Classic_Vault_Backup_Note,
	Classic_Terminal_Screen_Note,

	// window.*
	Window_App_Title,
	Window_Titlebar,
	Window_Workspace_Content,
	Window_Engine_Remastered,
	Window_Engine_Classic,
	Window_Engine_Toggle,
	Window_Engine_Switch_To_Classic,
	Window_Account_Preferences,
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
	Rail_Hide,
	Rail_Inbox_Unread_One,
	Rail_Inbox_Unread_Other,
	Rail_Elevated_Admin_One,
	Rail_Elevated_Admin_Other,
	Rail_Empty_Sessions,
	Rail_Waiting_Connection,
	Rail_Load_Failed,
	Rail_Toggle_Things,
	Rail_Open_Settings,
	Rail_Open_Inbox,
	Rail_Open_Home,
	Rail_Archive_Empty,
	Rail_Archive_View_All_Classic,
	Rail_Archive_Restore_And_Open,

	// tab.*
	Tab_Chat,
	Tab_Markdown,
	Tab_Canvas,
	Tab_Widget,
	Tab_Add_View,
	Tab_Close_Tab,
	Tab_Close_View,

	// menu.*
	Menu_Context_Menu,
	Menu_Submenu,
	Menu_Search_Actions,
	Menu_Split_Pane,
	Menu_Split_Right,
	Menu_Split_Down,
	Menu_Split_Left,
	Menu_Split_Up,
	Menu_Split_Right_Full,
	Menu_Split_Down_Full,
	Menu_Split_Left_Full,
	Menu_Split_Up_Full,
	Menu_Zoom_Pane,
	Menu_Close_Pane,
	Menu_Next_Tab,
	Menu_Move_To,
	Menu_Move_Group_Left,
	Menu_Move_Group_Right,
	Menu_Move_Group_Up,
	Menu_Move_Group_Down,
	Menu_Switch_Theme,
	Menu_Theme_Dark_Group,
	Menu_Theme_Light_Group,
	Menu_Theme_Dark_Group_Count,
	Menu_Theme_Light_Group_Count,
	Menu_Backdrop,
	Menu_Backdrop_Mica,
	Menu_Backdrop_Acrylic,
	Menu_Backdrop_Vibrancy,
	Menu_Backdrop_Opaque,
	Menu_Pin_Session,
	Menu_Unpin_Session,
	Menu_Rename_Session,
	Menu_Open_Session_Settings,
	Menu_Open_Plugins,
	Menu_Workspace_View,
	Menu_Quote_In_Reply,

	// palette.*
	Palette_Title,
	Palette_Search_Label,
	Palette_Search_Placeholder,
	Palette_Theme_Preview_Hint,
	Palette_Filter_Placeholder,
	Palette_No_Matches,
	Palette_Group_Commands,
	Palette_Group_Models,
	Palette_Cmd_Switch_Session,
	Palette_Cmd_Change_Model,
	Palette_Cmd_Thinking_Level,
	Palette_Cmd_Compact_Context,
	Palette_Cmd_Rename_Session,
	Palette_Cmd_Switch_Theme,
	Palette_Compact_Title,
	Palette_Compact_Placeholder,
	Palette_Compact_With_Instructions,
	Palette_Rename_Heading,
	Palette_Rename_Placeholder,
	Palette_Rename_To,
	Palette_Rename_Empty,
	Palette_Rename_Unchanged,
	Palette_Rename_Too_Long,
	Palette_Hint_Subpage,
	Palette_Hint_Back,

	// home.*
	Home_Tagline,
	Home_Sessions_Active_One,
	Home_Sessions_Active_Other,
	Home_Show_Around,
	Home_Tour_Subtitle,
	Home_Things_Count_One,
	Home_Things_Count_Other,
	Home_Provider_Status_Signed_In,
	Home_Provider_Status_Sign_In_Again,
	Home_Provider_Models_Count_One,
	Home_Provider_Models_Count_Other,
	Home_Global_Empty,
	Home_Global_No_Access,
	Home_Load_Failed,

	// start.*
	Start_What_To_Do,
	Start_Work_On,
	Start_Work_Without_Project,
	Start_No_Project,
	Start_Hero_Empty_Hint,
	Start_Creating_Session,
	Start_Composer_Placeholder,

	// composer.*
	Composer_Message_Label,
	Composer_Placeholder,
	Composer_Placeholder_Chat,
	Composer_Send,
	Composer_Send_Follow_Up,
	Composer_Stop,
	Composer_Stop_Agent,
	Composer_Mode_Steer,
	Composer_Mode_Steer_Desc,
	Composer_Mode_Follow_Up,
	Composer_Mode_Follow_Up_Desc,
	Composer_Mode_Chat,
	Composer_Mode_Chat_Desc,
	Composer_No_Model,
	Composer_No_Thinking_Levels,
	Composer_Models_Loading,
	Composer_Models_Unavailable,
	Composer_Billing_Subscription,
	Composer_Subagents_Title,
	Composer_Subagents_Running_Count,
	Composer_Subagents_Failed_Count,
	Composer_Subagents_Summary_Label,
	Composer_Usage_Cache_Hit,
	Composer_Usage_Context_Name,
	Composer_Usage_Context_Figure_Name,
	Composer_Usage_Context_Figure_No_Size,
	Composer_Usage_Context_Unknown_Name,
	Composer_Usage_Cache_Figure_Name,
	Composer_Usage_Cache_No_Request,
	Composer_Usage_Cost_Figure_Name,
	Composer_Compact_Now,
	Composer_Compact_Compacting,
	Composer_Paste_Too_Large,
	Composer_Mention_Files,
	Composer_Mention_Suggestions,
	Composer_Mention_Searching,
	Composer_Mention_Nothing_Found,
	Composer_Mention_Partial,
	Composer_Queued_Steer,
	Composer_Queued_Follow_Up,
	Composer_Queued_Gone,
	Composer_Queued_Unconfirmed,
	Composer_Queued_Author_Mode,
	Composer_Queued_A11y_Item,
	Composer_Queued_A11y_Item_Author,
	Composer_Queued_A11y_Edit,
	Composer_Queued_A11y_Cancel,
	Composer_Queued_A11y_Cancel_Empty,

	// transcript.*
	Transcript_Thought,
	Transcript_Step_Running,
	Transcript_Status_Failed,
	Transcript_Compaction_Summary,
	Transcript_Load_Failed,
	Transcript_Output,
	Transcript_Scroll_To_Bottom,
	Transcript_Mention_Unread,

	// changes.*
	Changes_Title,
	Changes_Scope_Uncommitted,
	Changes_Scope_All_Changes,
	Changes_Layout_Unified,
	Changes_Layout_Split,
	Changes_Files_Changed_One,
	Changes_Files_Changed_Other,
	Changes_Files_Count_One,
	Changes_Files_Count_Other,
	Changes_Commits_Count_One,
	Changes_Commits_Count_Other,
	Changes_Show_All_Commits_One,
	Changes_Show_All_Commits_Other,
	Changes_Commits_And_Files,
	Changes_Detached,
	Changes_No_Base,
	Changes_Viewed,
	Changes_No_Changes,
	Changes_Nowhere,
	Changes_No_Repository,
	Changes_Binary,
	Changes_Large_Diff,
	Changes_Show_Diff,
	Changes_Patch_Cut,
	Changes_Renamed_From,
	Changes_No_Text_Change,
	Changes_Status_Added,
	Changes_Status_Modified,
	Changes_Status_Deleted,
	Changes_Status_Renamed,
	Changes_Status_Copied,
	Changes_Status_Typechange,
	Changes_Load_Failed,
	Changes_Diff_Load_Failed,
	Changes_New_Folder,
	Changes_List_Cut,
	Changes_Stack_Cut,
	Changes_Many_Files,
	Changes_All_Files,
	Changes_No_Newline,
	Changes_Folders_Classic_Note,
	Changes_Collapse_File,
	Changes_Expand_File,
	Changes_Viewed_File,
	Changes_Open_File,
	Changes_Open_File_Path,

	// files.*
	Files_Title,
	Files_Parent_Folders,
	Files_Working_Folder,
	Files_Show_Hidden,
	Files_Hide_Hidden,
	Files_No_File,
	Files_Empty_Folder,
	Files_Too_Large,
	Files_Binary,
	Files_Unreachable,
	Files_Load_Failed,
	Files_Read_Failed,
	Files_Truncated,
	Files_More_Hidden_One,
	Files_More_Hidden_Other,
	Files_Failed_Retry,
	Files_Ellipsis,

	// terminals.*
	Terminals_Title,
	Terminals_Empty,
	Terminals_Nowhere,
	Terminals_Running,
	Terminals_Exited,
	Terminals_Load_Failed,

	// pane.*
	Pane_No_Session,

	// session_info.*
	Session_Info_Title,
	Session_Info_Tab_Overview,
	Session_Info_Tab_Trace,
	Session_Info_Tab_Prompt,
	Session_Info_Tab_Tasks,
	Session_Info_Section_Usage_Cost,
	Session_Info_Section_Live_Tasks,
	Session_Info_Session_Id,
	Common_Model,
	Transcript_Stopped,
	Session_Info_Thinking,
	Session_Info_Location,
	Session_Info_Tokens_Cumulative,
	Session_Info_Estimated_Cost,
	Session_Info_Empty,
	Session_Info_Load_Failed,
	Session_Info_No_Access,
	Session_Info_Trace_Empty,
	Session_Info_Prompt_Empty,
	Session_Info_Tasks_Empty,
	Session_Info_Status_Length,

	// session_settings.*
	Session_Settings_Title,
	// settings.*
	Settings_Title,
	Settings_Group_Model_Agent,
	Settings_Group_Prompts_Extensions,
	Settings_Group_Tools,
	Settings_Group_Environment_Security,
	Settings_Nav_Model_Providers,
	Settings_Nav_Session_Defaults,
	Settings_Nav_Agents_Skills,
	Settings_Nav_Mcp_Servers,
	Settings_Nav_Coding_Tools,
	Settings_Nav_Vault_Backup,
	Settings_Nav_Your_Settings,
	Settings_Providers_Section,
	Settings_Providers_Empty,
	Settings_Providers_No_Access,
	Settings_Providers_Classic_Hint,
	Settings_Load_Failed,
	Settings_Appearance_Backdrop_Material,
	Settings_Appearance_Palettes_Count,

	// plugins.*
	Plugins_Title,
	Plugins_Nothing_To_Apply,
	Plugins_Changes_To_Apply_One,
	Plugins_Changes_To_Apply_Other,
	Plugins_Apply_Changes_One,
	Plugins_Apply_Changes_Other,
	Plugins_Apply_Changes_Generic,
	Plugins_Applying,
	Plugins_Restart_Needed,
	Plugins_Group_Yours,
	Plugins_Group_Earendil,
	Plugins_State_Turning_On,
	Plugins_State_Turning_Off,
	Plugins_State_Loaded,
	Plugins_State_Changed,
	Plugins_State_Failed,
	Plugins_State_Needs_Install,
	Plugins_State_Refused,
	Plugins_State_Shadowed,
	Plugins_Changes_Applied,
	Plugins_Owner_Only,
	Plugins_Empty,
	Plugins_Load_Failed,
	Plugins_Locked_Hint,
	Plugins_Disable_Self_Title,
	Plugins_Disable_Self_Body,
	Plugins_Disable_Self_Confirm,
	Plugins_Apply_Restart_Notice,
	Plugins_Apply_Disconnected,

	// account.*
	Account_Nav_You,
	Account_Nav_Profile,
	Account_Nav_Yours,
	Account_Nav_Prefs,
	Account_Nav_Keys,
	Account_Nav_Security,
	Account_Nav_Signins,
	Account_Preferences_Title,
	Account_Preferences_Appearance,
	Account_Preferences_Region,
	Account_Preferences_Language,
	Account_Preferences_Language_Hint,
	Account_Preferences_Language_System,
	Account_Preferences_Language_Zh_Hans,
	Account_Preferences_Language_En,
	Account_Preferences_Language_Unavailable,
	Account_Preferences_Language_Other,
	Account_Preferences_Language_Save_Failed,
	Account_Preferences_Theme_Default_Dark,
	Account_Preferences_Theme_Merino_Dark,
	Account_Preferences_Theme_Default_Light,
	Account_Preferences_Theme_Merino_Light,
	Account_Preferences_Home,
	Account_Keys_Group_Panes,
	Account_Keys_Group_Window,
	Account_Keys_Classic_Hint,

	// inbox.*
	Inbox_Title,
	Inbox_Subtitle,
	Inbox_Waiting_For_Me,
	Inbox_History,
	Inbox_Empty,
	Inbox_History_Empty,
	Inbox_Load_Failed,
	Inbox_Select_Request,
	Inbox_Previous_Request,
	Inbox_Next_Request,
	Inbox_Open_Conversation,
	Inbox_Open_In_Session,
	Inbox_Kind_Permission,
	Inbox_Kind_Question,
	Inbox_Kind_Elevation,
	Inbox_Kind_Thing,
	Inbox_Kind_Mcp_Sign_In,
	Inbox_Kind_Other,
	Inbox_Status_Waiting_Approval,
	Inbox_Status_Waiting_Answer,
	Inbox_Status_Answered,
	Inbox_Status_Approved,
	Inbox_Status_Expired,
	Inbox_Status_Closed,
	Inbox_Status_Withdrawn,
	Inbox_Status_Unconfirmed,
	Inbox_Closed_At,
	Inbox_Closed_Why_Asker_Gone,
	Inbox_Closed_Why_Place_Gone,
	Inbox_History_Row_A11y,
	Inbox_Waiting_Row_A11y,
	Inbox_Context_Source,
	Inbox_Decline_Pending,
	Inbox_Declining,
	Inbox_Declined,
	Inbox_Decline_Failed,
	Inbox_Not_Sent,
	Inbox_Answered_By,
	Inbox_Answered_By_With_Answer,
	Inbox_Approved_By,
	Inbox_Declined_By,
	Inbox_Question_Placeholder,
	Inbox_Question_Submitting,
	Inbox_Question_Too_Long,
	Inbox_Question_Unconfirmed,

	// status.*
	Status_Operation_Failed,
	Status_Session_Operation_Failed,
	Status_Theme_Changed,
	Status_Backdrop_Changed,
	Status_Model_Changed,
	Status_Thinking_Changed,
	Status_Not_Connected,
	Status_Disconnected_In_Flight,
	Status_Sessions_Loading,
}

I18N_KEY_NAMES := [I18n_Key]string{
	.Common_Cancel               = "common.cancel",
	.Common_Close                = "common.close",
	.Common_Done                 = "common.done",
	.Common_Edit                 = "common.edit",
	.Common_Cut                  = "common.cut",
	.Common_Copy                 = "common.copy",
	.Common_Copied               = "common.copied",
	.Common_Paste                = "common.paste",
	.Common_Quote                = "common.quote",
	.Common_Undo                 = "common.undo",
	.Common_Retry                = "common.retry",
	.Common_Refresh              = "common.refresh",
	.Common_Search               = "common.search",
	.Common_Open                 = "common.open",
	.Common_View                 = "common.view",
	.Common_Archive              = "common.archive",
	.Common_Rename               = "common.rename",
	.Common_Submit               = "common.submit",
	.Common_Decline              = "common.decline",
	.Common_Share                = "common.share",
	.Common_Collapse             = "common.collapse",
	.Common_Expand               = "common.expand",
	.Common_Select               = "common.select",
	.Common_Global               = "common.global",
	.Common_Coding               = "common.coding",
	.Common_Session              = "common.session",
	.Common_Thinking_Level       = "common.thinking_level",
	.Common_Branch               = "common.branch",
	.Common_Size                 = "common.size",
	.Common_Owner                = "common.owner",
	.Common_Enabled              = "common.enabled",
	.Common_Disabled             = "common.disabled",
	.Common_Always_On            = "common.always_on",
	.Common_Off                  = "common.off",
	.Common_This_Device          = "common.this_device",
	.Common_Light                = "common.light",
	.Common_Dark                 = "common.dark",
	.Common_Level_Minimal        = "common.level.minimal",
	.Common_Level_Low            = "common.level.low",
	.Common_Level_Medium         = "common.level.medium",
	.Common_Level_High           = "common.level.high",
	.Common_Level_Xhigh          = "common.level.xhigh",
	.Common_Level_Max            = "common.level.max",
	.Common_Details              = "common.details",
	.Common_Loading              = "common.loading",
	.Common_Unavailable          = "common.unavailable",
	.Common_Count_Items_One      = "common.count_items.one",
	.Common_Count_Items_Other    = "common.count_items.other",
	.Common_Time_Just_Now        = "common.time.just_now",
	.Common_Time_Yesterday       = "common.time.yesterday",
	.Common_Time_Minutes_Ago     = "common.time.minutes_ago",
	.Common_Time_Hours_Ago       = "common.time.hours_ago",
	.Common_Time_Days_Ago        = "common.time.days_ago",
	.Common_Time_Ms              = "common.time.ms",
	.Common_Time_Seconds         = "common.time.seconds",

	.Classic_Open                = "classic.open",
	.Classic_Handle              = "classic.handle",
	.Classic_View                = "classic.view",
	.Classic_Fallback_Title      = "classic.fallback_title",
	.Classic_Fallback_Body       = "classic.fallback_body",
	.Classic_Custom_Route        = "classic.custom_route",
	.Classic_Vault_Backup_Note   = "classic.vault_backup_note",
	.Classic_Terminal_Screen_Note = "classic.terminal_screen_note",

	.Window_App_Title            = "window.app_title",
	.Window_Titlebar             = "window.titlebar",
	.Window_Workspace_Content    = "window.workspace_content",
	.Window_Engine_Remastered    = "window.engine.remastered",
	.Window_Engine_Classic       = "window.engine.classic",
	.Window_Engine_Toggle        = "window.engine.toggle",
	.Window_Engine_Switch_To_Classic = "window.engine.switch_to_classic",
	.Window_Account_Preferences  = "window.account_preferences",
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
	.Rail_Hide                   = "rail.hide",
	.Rail_Inbox_Unread_One       = "rail.inbox_unread.one",
	.Rail_Inbox_Unread_Other     = "rail.inbox_unread.other",
	.Rail_Elevated_Admin_One     = "rail.elevated_admin.one",
	.Rail_Elevated_Admin_Other   = "rail.elevated_admin.other",
	.Rail_Empty_Sessions         = "rail.empty_sessions",
	.Rail_Waiting_Connection     = "rail.waiting_connection",
	.Rail_Load_Failed            = "rail.load_failed",
	.Rail_Toggle_Things          = "rail.toggle_things",
	.Rail_Open_Settings          = "rail.open_settings",
	.Rail_Open_Inbox             = "rail.open_inbox",
	.Rail_Open_Home              = "rail.open_home",
	.Rail_Archive_Empty          = "rail.archive_empty",
	.Rail_Archive_View_All_Classic = "rail.archive_view_all_classic",
	.Rail_Archive_Restore_And_Open = "rail.archive_restore_and_open",

	.Tab_Chat                    = "tab.chat",
	.Tab_Markdown                = "tab.markdown",
	.Tab_Canvas                  = "tab.canvas",
	.Tab_Widget                  = "tab.widget",
	.Tab_Add_View                = "tab.add_view",
	.Tab_Close_Tab               = "tab.close_tab",
	.Tab_Close_View              = "tab.close_view",

	.Menu_Context_Menu           = "menu.context_menu",
	.Menu_Submenu                = "menu.submenu",
	.Menu_Search_Actions         = "menu.search_actions",
	.Menu_Split_Pane             = "menu.split_pane",
	.Menu_Split_Right            = "menu.split.right",
	.Menu_Split_Down             = "menu.split.down",
	.Menu_Split_Left             = "menu.split.left",
	.Menu_Split_Up               = "menu.split.up",
	.Menu_Split_Right_Full       = "menu.split_right_full",
	.Menu_Split_Down_Full        = "menu.split_down_full",
	.Menu_Split_Left_Full        = "menu.split_left_full",
	.Menu_Split_Up_Full          = "menu.split_up_full",
	.Menu_Zoom_Pane              = "menu.zoom_pane",
	.Menu_Close_Pane             = "menu.close_pane",
	.Menu_Next_Tab               = "menu.next_tab",
	.Menu_Move_To                = "menu.move_to",
	.Menu_Move_Group_Left        = "menu.move.group_left",
	.Menu_Move_Group_Right       = "menu.move.group_right",
	.Menu_Move_Group_Up          = "menu.move.group_up",
	.Menu_Move_Group_Down        = "menu.move.group_down",
	.Menu_Switch_Theme           = "menu.switch_theme",
	.Menu_Theme_Dark_Group       = "menu.theme.dark_group",
	.Menu_Theme_Light_Group      = "menu.theme.light_group",
	.Menu_Theme_Dark_Group_Count = "menu.theme.dark_group_count",
	.Menu_Theme_Light_Group_Count = "menu.theme.light_group_count",
	.Menu_Backdrop               = "menu.backdrop",
	.Menu_Backdrop_Mica          = "menu.backdrop.mica",
	.Menu_Backdrop_Acrylic       = "menu.backdrop.acrylic",
	.Menu_Backdrop_Vibrancy      = "menu.backdrop.vibrancy",
	.Menu_Backdrop_Opaque        = "menu.backdrop.opaque",
	.Menu_Pin_Session            = "menu.pin_session",
	.Menu_Unpin_Session          = "menu.unpin_session",
	.Menu_Rename_Session         = "menu.rename_session",
	.Menu_Open_Session_Settings  = "menu.open_session_settings",
	.Menu_Open_Plugins           = "menu.open_plugins",
	.Menu_Workspace_View         = "menu.workspace_view",
	.Menu_Quote_In_Reply         = "menu.quote_in_reply",

	.Palette_Title               = "palette.title",
	.Palette_Search_Label        = "palette.search_label",
	.Palette_Search_Placeholder  = "palette.search_placeholder",
	.Palette_Theme_Preview_Hint  = "palette.theme_preview_hint",
	.Palette_Filter_Placeholder  = "palette.filter_placeholder",
	.Palette_No_Matches          = "palette.no_matches",
	.Palette_Group_Commands      = "palette.group.commands",
	.Palette_Group_Models        = "palette.group.models",
	.Palette_Cmd_Switch_Session  = "palette.cmd.switch_session",
	.Palette_Cmd_Change_Model    = "palette.cmd.change_model",
	.Palette_Cmd_Thinking_Level  = "palette.cmd.thinking_level",
	.Palette_Cmd_Compact_Context = "palette.cmd.compact_context",
	.Palette_Cmd_Rename_Session  = "palette.cmd.rename_session",
	.Palette_Cmd_Switch_Theme    = "palette.cmd.switch_theme",
	.Palette_Compact_Title       = "palette.compact.title",
	.Palette_Compact_Placeholder = "palette.compact.placeholder",
	.Palette_Compact_With_Instructions = "palette.compact.with_instructions",
	.Palette_Rename_Heading      = "palette.rename.heading",
	.Palette_Rename_Placeholder  = "palette.rename.placeholder",
	.Palette_Rename_To           = "palette.rename.to",
	.Palette_Rename_Empty        = "palette.rename.empty",
	.Palette_Rename_Unchanged    = "palette.rename.unchanged",
	.Palette_Rename_Too_Long     = "palette.rename.too_long",
	.Palette_Hint_Subpage        = "palette.hint.subpage",
	.Palette_Hint_Back           = "palette.hint.back",

	.Home_Tagline                = "home.tagline",
	.Home_Sessions_Active_One    = "home.sessions_active.one",
	.Home_Sessions_Active_Other  = "home.sessions_active.other",
	.Home_Show_Around            = "home.show_around",
	.Home_Tour_Subtitle          = "home.tour_subtitle",
	.Home_Things_Count_One       = "home.things_count.one",
	.Home_Things_Count_Other     = "home.things_count.other",
	.Home_Provider_Status_Signed_In     = "home.provider.status.signed_in",
	.Home_Provider_Status_Sign_In_Again = "home.provider.status.sign_in_again",
	.Home_Provider_Models_Count_One     = "home.provider.models_count.one",
	.Home_Provider_Models_Count_Other   = "home.provider.models_count.other",
	.Home_Global_Empty           = "home.global_empty",
	.Home_Global_No_Access       = "home.global_no_access",
	.Home_Load_Failed            = "home.load_failed",

	.Start_What_To_Do            = "start.what_to_do",
	.Start_Work_On               = "start.work_on",
	.Start_Work_Without_Project  = "start.work_without_project",
	.Start_No_Project            = "start.no_project",
	.Start_Hero_Empty_Hint       = "start.hero_empty_hint",
	.Start_Creating_Session      = "start.creating_session",
	.Start_Composer_Placeholder  = "start.composer_placeholder",

	.Composer_Message_Label      = "composer.message_label",
	.Composer_Placeholder        = "composer.placeholder",
	.Composer_Placeholder_Chat   = "composer.placeholder_chat",
	.Composer_Send               = "composer.send",
	.Composer_Send_Follow_Up     = "composer.send_follow_up",
	.Composer_Stop               = "composer.stop",
	.Composer_Stop_Agent         = "composer.stop_agent",
	.Composer_Mode_Steer         = "composer.mode.steer",
	.Composer_Mode_Steer_Desc    = "composer.mode.steer_desc",
	.Composer_Mode_Follow_Up     = "composer.mode.follow_up",
	.Composer_Mode_Follow_Up_Desc = "composer.mode.follow_up_desc",
	.Composer_Mode_Chat          = "composer.mode.chat",
	.Composer_Mode_Chat_Desc     = "composer.mode.chat_desc",
	.Composer_No_Model           = "composer.no_model",
	.Composer_No_Thinking_Levels = "composer.no_thinking_levels",
	.Composer_Models_Loading     = "composer.models_loading",
	.Composer_Models_Unavailable = "composer.models_unavailable",
	.Composer_Billing_Subscription = "composer.billing_subscription",
	.Composer_Subagents_Title    = "composer.subagents.title",
	.Composer_Subagents_Running_Count = "composer.subagents.running_count",
	.Composer_Subagents_Failed_Count = "composer.subagents.failed_count",
	.Composer_Subagents_Summary_Label = "composer.subagents.summary_label",
	.Composer_Usage_Cache_Hit    = "composer.usage.cache_hit",
	.Composer_Usage_Context_Name = "composer.usage.context_name",
	.Composer_Usage_Context_Figure_Name = "composer.usage.context_figure_name",
	.Composer_Usage_Context_Figure_No_Size = "composer.usage.context_figure_no_size",
	.Composer_Usage_Context_Unknown_Name = "composer.usage.context_unknown_name",
	.Composer_Usage_Cache_Figure_Name = "composer.usage.cache_figure_name",
	.Composer_Usage_Cache_No_Request = "composer.usage.cache_no_request",
	.Composer_Usage_Cost_Figure_Name = "composer.usage.cost_figure_name",
	.Composer_Compact_Now        = "composer.compact.now",
	.Composer_Compact_Compacting = "composer.compact.compacting",
	.Composer_Paste_Too_Large    = "composer.paste_too_large",
	.Composer_Mention_Files      = "composer.mention_files",
	.Composer_Mention_Suggestions = "composer.mention_suggestions",
	.Composer_Mention_Searching  = "composer.mention_searching",
	.Composer_Mention_Nothing_Found = "composer.mention_nothing_found",
	.Composer_Mention_Partial    = "composer.mention_partial",
	.Composer_Queued_Steer       = "composer.queued.steer",
	.Composer_Queued_Follow_Up   = "composer.queued.follow_up",
	.Composer_Queued_Gone        = "composer.queued.gone",
	.Composer_Queued_Unconfirmed = "composer.queued.unconfirmed",
	.Composer_Queued_Author_Mode = "composer.queued.author_mode",
	.Composer_Queued_A11y_Item   = "composer.queued.a11y_item",
	.Composer_Queued_A11y_Item_Author = "composer.queued.a11y_item_author",
	.Composer_Queued_A11y_Edit   = "composer.queued.a11y_edit",
	.Composer_Queued_A11y_Cancel = "composer.queued.a11y_cancel",
	.Composer_Queued_A11y_Cancel_Empty = "composer.queued.a11y_cancel_empty",

	.Transcript_Thought          = "transcript.thought",
	.Transcript_Step_Running     = "transcript.step.running",
	.Transcript_Status_Failed    = "transcript.status.failed",
	.Transcript_Compaction_Summary = "transcript.compaction_summary",
	.Transcript_Load_Failed      = "transcript.load_failed",
	.Transcript_Output           = "transcript.output",
	.Transcript_Scroll_To_Bottom = "transcript.scroll_to_bottom",
	.Transcript_Mention_Unread   = "transcript.mention_unread",

	.Changes_Title                  = "changes.title",
	.Changes_Scope_Uncommitted      = "changes.scope.uncommitted",
	.Changes_Scope_All_Changes      = "changes.scope.all_changes",
	.Changes_Layout_Unified         = "changes.layout.unified",
	.Changes_Layout_Split           = "changes.layout.split",
	.Changes_Files_Changed_One      = "changes.files_changed.one",
	.Changes_Files_Changed_Other    = "changes.files_changed.other",
	.Changes_Files_Count_One        = "changes.files_count.one",
	.Changes_Files_Count_Other      = "changes.files_count.other",
	.Changes_Commits_Count_One      = "changes.commits_count.one",
	.Changes_Commits_Count_Other    = "changes.commits_count.other",
	.Changes_Show_All_Commits_One   = "changes.show_all_commits.one",
	.Changes_Show_All_Commits_Other = "changes.show_all_commits.other",
	.Changes_Commits_And_Files      = "changes.commits_and_files",
	.Changes_Detached               = "changes.detached",
	.Changes_No_Base                = "changes.no_base",
	.Changes_Viewed                 = "changes.viewed",
	.Changes_No_Changes             = "changes.no_changes",
	.Changes_Nowhere                = "changes.nowhere",
	.Changes_No_Repository          = "changes.no_repository",
	.Changes_Binary                 = "changes.binary",
	.Changes_Large_Diff             = "changes.large_diff",
	.Changes_Show_Diff              = "changes.show_diff",
	.Changes_Patch_Cut              = "changes.patch_cut",
	.Changes_Renamed_From           = "changes.renamed_from",
	.Changes_No_Text_Change         = "changes.no_text_change",
	.Changes_Status_Added           = "changes.status.added",
	.Changes_Status_Modified        = "changes.status.modified",
	.Changes_Status_Deleted         = "changes.status.deleted",
	.Changes_Status_Renamed         = "changes.status.renamed",
	.Changes_Status_Copied          = "changes.status.copied",
	.Changes_Status_Typechange      = "changes.status.typechange",
	.Changes_Load_Failed            = "changes.load_failed",
	.Changes_Diff_Load_Failed       = "changes.diff_load_failed",
	.Changes_New_Folder             = "changes.new_folder",
	.Changes_List_Cut               = "changes.list_cut",
	.Changes_Stack_Cut              = "changes.stack_cut",
	.Changes_Many_Files             = "changes.many_files",
	.Changes_All_Files              = "changes.all_files",
	.Changes_No_Newline             = "changes.no_newline",
	.Changes_Folders_Classic_Note   = "changes.folders_classic_note",
	.Changes_Collapse_File          = "changes.collapse_file",
	.Changes_Expand_File            = "changes.expand_file",
	.Changes_Viewed_File            = "changes.viewed_file",
	.Changes_Open_File              = "changes.open_file",
	.Changes_Open_File_Path         = "changes.open_file_path",

	.Files_Title                 = "files.title",
	.Files_Parent_Folders        = "files.parent_folders",
	.Files_Working_Folder        = "files.working_folder",
	.Files_Show_Hidden           = "files.show_hidden",
	.Files_Hide_Hidden           = "files.hide_hidden",
	.Files_No_File               = "files.no_file",
	.Files_Empty_Folder          = "files.empty_folder",
	.Files_Too_Large             = "files.too_large",
	.Files_Binary                = "files.binary",
	.Files_Unreachable           = "files.unreachable",
	.Files_Load_Failed           = "files.load_failed",
	.Files_Read_Failed           = "files.read_failed",
	.Files_Truncated             = "files.truncated",
	.Files_More_Hidden_One       = "files.more_hidden.one",
	.Files_More_Hidden_Other     = "files.more_hidden.other",
	.Files_Failed_Retry          = "files.failed_retry",
	.Files_Ellipsis              = "files.ellipsis",

	.Terminals_Title             = "terminals.title",
	.Terminals_Empty             = "terminals.empty",
	.Terminals_Nowhere           = "terminals.nowhere",
	.Terminals_Running           = "terminals.running",
	.Terminals_Exited            = "terminals.exited",
	.Terminals_Load_Failed       = "terminals.load_failed",
	.Pane_No_Session             = "pane.no_session",
	.Session_Info_Title          = "session_info.title",
	.Session_Info_Tab_Overview   = "session_info.tab.overview",
	.Session_Info_Tab_Trace      = "session_info.tab.trace",
	.Session_Info_Tab_Prompt     = "session_info.tab.prompt",
	.Session_Info_Tab_Tasks      = "session_info.tab.tasks",
	.Session_Info_Section_Usage_Cost = "session_info.section.usage_cost",
	.Session_Info_Section_Live_Tasks = "session_info.section.live_tasks",
	.Session_Info_Session_Id     = "session_info.session_id",
	.Common_Model                = "common.model",
	.Transcript_Stopped          = "transcript.stopped",
	.Session_Info_Thinking       = "session_info.thinking",
	.Session_Info_Location       = "session_info.location",
	.Session_Info_Tokens_Cumulative = "session_info.tokens_cumulative",
	.Session_Info_Estimated_Cost = "session_info.estimated_cost",
	.Session_Info_Empty          = "session_info.empty",
	.Session_Info_Load_Failed    = "session_info.load_failed",
	.Session_Info_No_Access      = "session_info.no_access",
	.Session_Info_Trace_Empty    = "session_info.trace_empty",
	.Session_Info_Prompt_Empty   = "session_info.prompt_empty",
	.Session_Info_Tasks_Empty    = "session_info.tasks_empty",
	.Session_Info_Status_Length  = "session_info.status.length",
	.Session_Settings_Title      = "session_settings.title",

	.Settings_Title                       = "settings.title",
	.Settings_Group_Model_Agent           = "settings.group.model_agent",
	.Settings_Group_Prompts_Extensions    = "settings.group.prompts_extensions",
	.Settings_Group_Tools                 = "settings.group.tools",
	.Settings_Group_Environment_Security  = "settings.group.environment_security",
	.Settings_Nav_Model_Providers         = "settings.nav.model_providers",
	.Settings_Nav_Session_Defaults        = "settings.nav.session_defaults",
	.Settings_Nav_Agents_Skills           = "settings.nav.agents_skills",
	.Settings_Nav_Mcp_Servers             = "settings.nav.mcp_servers",
	.Settings_Nav_Coding_Tools            = "settings.nav.coding_tools",
	.Settings_Nav_Vault_Backup            = "settings.nav.vault_backup",
	.Settings_Nav_Your_Settings           = "settings.nav.your_settings",
	.Settings_Providers_Section           = "settings.providers.section",
	.Settings_Providers_Empty             = "settings.providers.empty",
	.Settings_Providers_No_Access         = "settings.providers.no_access",
	.Settings_Providers_Classic_Hint      = "settings.providers.classic_hint",
	.Settings_Load_Failed                 = "settings.load_failed",
	.Settings_Appearance_Backdrop_Material = "settings.appearance.backdrop_material",
	.Settings_Appearance_Palettes_Count   = "settings.appearance.palettes_count",

	.Plugins_Title                        = "plugins.title",
	.Plugins_Nothing_To_Apply             = "plugins.nothing_to_apply",
	.Plugins_Changes_To_Apply_One         = "plugins.changes_to_apply.one",
	.Plugins_Changes_To_Apply_Other       = "plugins.changes_to_apply.other",
	.Plugins_Apply_Changes_One            = "plugins.apply_changes.one",
	.Plugins_Apply_Changes_Other          = "plugins.apply_changes.other",
	.Plugins_Apply_Changes_Generic        = "plugins.apply_changes_generic",
	.Plugins_Applying                     = "plugins.applying",
	.Plugins_Restart_Needed               = "plugins.restart_needed",
	.Plugins_Group_Yours                  = "plugins.group.yours",
	.Plugins_Group_Earendil               = "plugins.group.earendil",
	.Plugins_State_Turning_On             = "plugins.state.turning_on",
	.Plugins_State_Turning_Off            = "plugins.state.turning_off",
	.Plugins_State_Loaded                 = "plugins.state.loaded",
	.Plugins_State_Changed                = "plugins.state.changed",
	.Plugins_State_Failed                 = "plugins.state.failed",
	.Plugins_State_Needs_Install          = "plugins.state.needs_install",
	.Plugins_State_Refused                = "plugins.state.refused",
	.Plugins_State_Shadowed               = "plugins.state.shadowed",
	.Plugins_Changes_Applied              = "plugins.changes_applied",
	.Plugins_Owner_Only                   = "plugins.owner_only",
	.Plugins_Empty                        = "plugins.empty",
	.Plugins_Load_Failed                  = "plugins.load_failed",
	.Plugins_Locked_Hint                  = "plugins.locked_hint",
	.Plugins_Disable_Self_Title           = "plugins.disable_self.title",
	.Plugins_Disable_Self_Body            = "plugins.disable_self.body",
	.Plugins_Disable_Self_Confirm         = "plugins.disable_self.confirm",
	.Plugins_Apply_Restart_Notice         = "plugins.apply_restart_notice",
	.Plugins_Apply_Disconnected           = "plugins.apply_disconnected",

	.Account_Nav_You                      = "account.nav.you",
	.Account_Nav_Profile                  = "account.nav.profile",
	.Account_Nav_Yours                    = "account.nav.yours",
	.Account_Nav_Prefs                    = "account.nav.prefs",
	.Account_Nav_Keys                     = "account.nav.keys",
	.Account_Nav_Security                 = "account.nav.security",
	.Account_Nav_Signins                  = "account.nav.signins",
	.Account_Preferences_Title            = "account.preferences.title",
	.Account_Preferences_Appearance       = "account.preferences.appearance",
	.Account_Preferences_Region           = "account.preferences.region",
	.Account_Preferences_Language         = "account.preferences.language",
	.Account_Preferences_Language_Hint    = "account.preferences.language_hint",
	.Account_Preferences_Language_System  = "account.preferences.language.system",
	.Account_Preferences_Language_Zh_Hans = "account.preferences.language.zh_hans",
	.Account_Preferences_Language_En      = "account.preferences.language.en",
	.Account_Preferences_Language_Unavailable = "account.preferences.language_unavailable",
	.Account_Preferences_Language_Other       = "account.preferences.language_other",
	.Account_Preferences_Language_Save_Failed = "account.preferences.language_save_failed",
	.Account_Preferences_Theme_Default_Dark   = "account.preferences.theme.default_dark",
	.Account_Preferences_Theme_Merino_Dark    = "account.preferences.theme.merino_dark",
	.Account_Preferences_Theme_Default_Light  = "account.preferences.theme.default_light",
	.Account_Preferences_Theme_Merino_Light   = "account.preferences.theme.merino_light",
	.Account_Preferences_Home             = "account.preferences.home",
	.Account_Keys_Group_Panes             = "account.keys.group.panes",
	.Account_Keys_Group_Window            = "account.keys.group.window",
	.Account_Keys_Classic_Hint            = "account.keys.classic_hint",

	.Inbox_Title                 = "inbox.title",
	.Inbox_Subtitle              = "inbox.subtitle",
	.Inbox_Waiting_For_Me        = "inbox.waiting_for_me",
	.Inbox_History               = "inbox.history",
	.Inbox_Empty                 = "inbox.empty",
	.Inbox_History_Empty         = "inbox.history_empty",
	.Inbox_Load_Failed           = "inbox.load_failed",
	.Inbox_Select_Request        = "inbox.select_request",
	.Inbox_Previous_Request      = "inbox.previous_request",
	.Inbox_Next_Request          = "inbox.next_request",
	.Inbox_Open_Conversation     = "inbox.open_conversation",
	.Inbox_Open_In_Session       = "inbox.open_in_session",
	.Inbox_Kind_Permission       = "inbox.kind.permission",
	.Inbox_Kind_Question         = "inbox.kind.question",
	.Inbox_Kind_Elevation        = "inbox.kind.elevation",
	.Inbox_Kind_Thing            = "inbox.kind.thing",
	.Inbox_Kind_Mcp_Sign_In      = "inbox.kind.mcp_sign_in",
	.Inbox_Kind_Other            = "inbox.kind.other",
	.Inbox_Status_Waiting_Approval = "inbox.status.waiting_approval",
	.Inbox_Status_Waiting_Answer = "inbox.status.waiting_answer",
	.Inbox_Status_Answered       = "inbox.status.answered",
	.Inbox_Status_Approved       = "inbox.status.approved",
	.Inbox_Status_Expired        = "inbox.status.expired",
	.Inbox_Status_Closed         = "inbox.status.closed",
	.Inbox_Status_Withdrawn      = "inbox.status.withdrawn",
	.Inbox_Status_Unconfirmed    = "inbox.status.unconfirmed",
	.Inbox_Closed_At             = "inbox.closed_at",
	.Inbox_Closed_Why_Asker_Gone = "inbox.closed_why.asker_gone",
	.Inbox_Closed_Why_Place_Gone = "inbox.closed_why.place_gone",
	.Inbox_History_Row_A11y      = "inbox.history_row_a11y",
	.Inbox_Waiting_Row_A11y      = "inbox.waiting_row_a11y",
	.Inbox_Context_Source        = "inbox.context_source",
	.Inbox_Decline_Pending       = "inbox.decline_pending",
	.Inbox_Declining             = "inbox.declining",
	.Inbox_Declined              = "inbox.declined",
	.Inbox_Decline_Failed        = "inbox.decline_failed",
	.Inbox_Not_Sent              = "inbox.not_sent",
	.Inbox_Answered_By           = "inbox.answered_by",
	.Inbox_Answered_By_With_Answer = "inbox.answered_by_with_answer",
	.Inbox_Approved_By           = "inbox.approved_by",
	.Inbox_Declined_By           = "inbox.declined_by",
	.Inbox_Question_Placeholder  = "inbox.question.placeholder",
	.Inbox_Question_Submitting   = "inbox.question.submitting",
	.Inbox_Question_Too_Long     = "inbox.question.too_long",
	.Inbox_Question_Unconfirmed  = "inbox.question.unconfirmed",

	.Status_Operation_Failed     = "status.operation_failed",
	.Status_Session_Operation_Failed = "status.session_operation_failed",
	.Status_Theme_Changed        = "status.theme_changed",
	.Status_Backdrop_Changed     = "status.backdrop_changed",
	.Status_Model_Changed        = "status.model_changed",
	.Status_Thinking_Changed     = "status.thinking_changed",
	.Status_Not_Connected        = "status.not_connected",
	.Status_Disconnected_In_Flight = "status.disconnected_in_flight",
	.Status_Sessions_Loading     = "status.sessions_loading",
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

// Splits a localized template around `{placeholder}` into prefix and suffix fragments so the
// placeholder value can be styled separately (e.g. bold project name in `start.work_on`),
// preserving Han-adjacent space collapsing and pseudo-locale markers on non-empty fragments.
i18n_split_template :: proc(
	state: ^I18n_State,
	key: I18n_Key,
	placeholder: string,
	value: string,
	allocator := context.temp_allocator,
) -> (prefix: string, suffix: string, ok: bool) {
	tmpl := i18n_raw(state, key)
	needle := strings.concatenate({"{", placeholder, "}"}, context.temp_allocator)
	idx := strings.index(tmpl, needle)
	if idx < 0 {
		return i18n_tr(state, key, allocator), "", false
	}
	pre := tmpl[:idx]
	suf := tmpl[idx + len(needle):]

	if len(value) > 0 {
		first_r, _ := utf8.decode_rune_in_string(value)
		if is_han_rune(first_r) && len(pre) >= 2 && pre[len(pre) - 1] == ' ' {
			prev_r, _ := utf8.decode_last_rune_in_string(pre[:len(pre) - 1])
			if is_han_rune(prev_r) {
				pre = pre[:len(pre) - 1]
			}
		}
		last_r, _ := utf8.decode_last_rune_in_string(value)
		if is_han_rune(last_r) && len(suf) >= 2 && suf[0] == ' ' {
			next_r, _ := utf8.decode_rune_in_string(suf[1:])
			if is_han_rune(next_r) {
				suf = suf[1:]
			}
		}
	}

	if state.pseudo_mode {
		if len(pre) > 0 {
			pre = fmt.aprintf("⟦%s⟧", pre, allocator = allocator)
		}
		if len(suf) > 0 {
			suf = fmt.aprintf("⟦%s⟧", suf, allocator = allocator)
		}
	}
	return pre, suf, true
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
// `tz == nil` means UTC, as in `core:time/timezone`; callers must check that the zone is known.
// Returns "" when `ts_ms <= 0` (unknown timestamp, never fakes 1970).
format_timestamp_ms :: proc(ts_ms: i64, now_utc: time.Time, tz: ^datetime.TZ_Region, allocator := context.temp_allocator) -> string {
	if ts_ms <= 0 {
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

// Formats a relative timestamp from `now_utc` without scheduling any refresh timers (zero idle frames).
format_relative_time_ms :: proc(s: ^I18n_State, ts_ms: i64, now_utc: time.Time, tz: ^datetime.TZ_Region, allocator := context.temp_allocator) -> string {
	if ts_ms <= 0 do return ""
	now_ms := time.to_unix_nanoseconds(now_utc) / 1_000_000
	diff_s := (now_ms - ts_ms) / 1000
	if diff_s < 0 do diff_s = 0
	if diff_s < 60 {
		return strings.clone(i18n_tr(s, .Common_Time_Just_Now), allocator)
	}
	if diff_s < 3600 {
		mins := fmt.tprintf("%d", diff_s / 60)
		return i18n_tr_fmt(s, .Common_Time_Minutes_Ago, {{key = "count", value = mins}}, allocator)
	}
	if diff_s < 86400 {
		hrs := fmt.tprintf("%d", diff_s / 3600)
		return i18n_tr_fmt(s, .Common_Time_Hours_Ago, {{key = "count", value = hrs}}, allocator)
	}
	if diff_s < 2 * 86400 {
		return strings.clone(i18n_tr(s, .Common_Time_Yesterday), allocator)
	}
	if diff_s < 30 * 86400 {
		days := fmt.tprintf("%d", diff_s / 86400)
		return i18n_tr_fmt(s, .Common_Time_Days_Ago, {{key = "count", value = days}}, allocator)
	}
	return format_timestamp_ms(ts_ms, now_utc, tz, allocator)
}
