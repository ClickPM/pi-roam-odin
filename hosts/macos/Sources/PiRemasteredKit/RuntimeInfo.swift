// Public runtime diagnostics exposed to the executable target.

public enum OdinRuntimeInfo {
	public static var modeDescription: String {
		#if PI_ODIN_SHIM
		"shim"
		#else
		"static"
		#endif
	}
}
