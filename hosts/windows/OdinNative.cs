// Native AOT compatible P/Invoke bindings for `pi_odin.dll` (`odin/abi/pi_odin.h`, ABI v1).
using System.Runtime.InteropServices;

namespace Pi;

static unsafe partial class OdinNative
{
	public const uint AbiVersion = 1u;

	[StructLayout(LayoutKind.Sequential)]
	public struct PiOdinStr
	{
		public byte* Ptr;
		public nuint Len;
	}

	[StructLayout(LayoutKind.Sequential)]
	public struct PiOdinRect
	{
		public float X;
		public float Y;
		public float W;
		public float H;
	}

	public enum SurfaceKind : int
	{
		MetalLayer = 1,
		SwapChainPanel = 2,
	}

	public enum HitKind : int
	{
		None = 0,
		Drag = 1,
		Control = 2,
		Text = 3,
	}

	[StructLayout(LayoutKind.Sequential)]
	public struct SurfaceDesc
	{
		public uint StructSize;
		public SurfaceKind Kind;
		public nint NativeHandle;
		public float Width;
		public float Height;
		public float Scale;
	}

	[LibraryImport("pi_odin")]
	public static partial uint pi_odin_abi_version();

	[LibraryImport("pi_odin")]
	public static partial nint pi_odin_engine_create(void* host);

	[LibraryImport("pi_odin")]
	public static partial void pi_odin_engine_destroy(nint engine);

	[LibraryImport("pi_odin")]
	public static partial nint pi_odin_view_create(nint engine, in SurfaceDesc desc);

	[LibraryImport("pi_odin")]
	public static partial void pi_odin_view_destroy(nint view);

	[LibraryImport("pi_odin")]
	public static partial void pi_odin_view_resize(nint view, float width, float height, float scale);

	[LibraryImport("pi_odin")]
	public static partial void pi_odin_view_set_active(nint view, [MarshalAs(UnmanagedType.I1)] bool active);

	[LibraryImport("pi_odin")]
	[return: MarshalAs(UnmanagedType.I1)]
	public static partial bool pi_odin_view_frame(nint view, double nowSeconds);

	[LibraryImport("pi_odin")]
	public static partial HitKind pi_odin_view_hit_test(nint view, float x, float y);
}
