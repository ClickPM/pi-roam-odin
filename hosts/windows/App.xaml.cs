// Custom application entry point in namespace `Pi` (`x:Class="Pi.App"`), supplying `App.End`
// expected by linked upstream `PiWindow` files and attaching `OdinLayer` at launch without
// modifying a single byte in `vendor/pi`.
using Microsoft.UI.Xaml;
using Pi.Core;

namespace Pi;

/// <summary>Pi Roam Remastered WinUI 3 host application.</summary>
public partial class App : Application
{
	PiWindow? window;
	OdinLayer? odinLayer;

	/// <summary>Initializes XAML resources and crash logging.</summary>
	public App()
	{
		InitializeComponent();
		UnhandledException += (_, args) => Log(args.Exception);
	}

	/// <inheritdoc/>
	protected override void OnLaunched(LaunchActivatedEventArgs args)
	{
		window = new PiWindow(PiChoice.Of(Environment.GetCommandLineArgs(), Environment.CurrentDirectory));
		odinLayer = OdinLayer.Attach(window);
		window.Activate();
	}

	/// <summary>
	/// Records a redacted crash trace line and terminates immediately, matching upstream `Pi.App.End`.
	/// </summary>
	public static void End(Exception error)
	{
		try
		{
			Log(error);
		}
		finally
		{
			Environment.FailFast($"Pi Roam Remastered ended: {error.GetType().FullName} 0x{error.HResult:X8}");
		}
	}

	static void Log(Exception error)
	{
		Directory.CreateDirectory(AppPackage.DataFolder);
		File.AppendAllText(
			Path.Combine(AppPackage.DataFolder, "crash.log"),
			CrashLine.Of(error, DateTimeOffset.Now) + Environment.NewLine);
	}
}
