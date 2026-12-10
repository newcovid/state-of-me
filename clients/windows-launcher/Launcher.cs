using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

// Compatibility entrypoint for installed older development previews.
internal static class Launcher
{
    [STAThread]
    private static void Main()
    {
        string app = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "StateOfMe", "app", "StateOfMe.exe");
        if (!File.Exists(app))
        {
            MessageBox.Show("未找到当前版本，请先安装 State of Me Windows 客户端。", "State of Me");
            return;
        }
        Process.Start(new ProcessStartInfo(app) { WorkingDirectory = Path.GetDirectoryName(app), UseShellExecute = true });
    }
}
