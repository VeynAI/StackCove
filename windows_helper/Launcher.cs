using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("StackCove Windows")]
[assembly: AssemblyProduct("StackCove Windows")]
[assembly: AssemblyFileVersion("1.0.0.0")]
[assembly: AssemblyVersion("1.0.0.0")]

internal static class Launcher
{
    [STAThread]
    private static int Main()
    {
        string folder = AppDomain.CurrentDomain.BaseDirectory;
        string executable = Path.Combine(folder, "runtime", "pythonw.exe");
        string entry = Path.Combine(folder, "app", "windows_helper", "main.py");
        try
        {
            if (!File.Exists(entry) || !File.Exists(executable))
                throw new FileNotFoundException();
            using (Process child = Process.Start(new ProcessStartInfo {
                FileName = executable,
                Arguments = "-E -s -B \"" + entry + "\"",
                WorkingDirectory = folder,
                UseShellExecute = false
            })) { }
            return 0;
        }
        catch (Exception error)
        {
            MessageBox.Show("请完整解压 ZIP 后再打开 StackCove Windows。\n" + error.Message,
                "StackCove Windows", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
