// Portable devmenu launcher. The PowerShell scripts are embedded as resources; on start they are
// extracted to %LOCALAPPDATA%\devmenu\app\<version>-<hash>\ (once per build) and run with pwsh.
// Written for the C# 5 compiler that ships with .NET Framework (csc.exe), so no SDK is needed.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Windows.Forms;

static class DevmenuLauncher
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hWnd);

    const string Prefix = "app/";   // resource names are "app/<relative path>"

    [STAThread]
    static int Main(string[] args)
    {
        string mode = args.Length == 0 ? "gui" : args[0].ToLowerInvariant();
        if (mode == "--version") { MessageBox.Show("devmenu " + BuildInfo.Version, "Devmenu"); return 0; }

        if (mode == "gui" || mode == "tray")
        {
            // Already running (possibly hidden in the tray): show that window instead of starting a second one.
            IntPtr w = FindWindow(null, "Devmenu");
            if (w != IntPtr.Zero)
            {
                if (mode == "tray") return 0;
                ShowWindow(w, IsIconic(w) ? 9 : 5); // SW_RESTORE : SW_SHOW
                SetForegroundWindow(w);
                return 0;
            }
        }

        string pwsh = FindPwsh();
        if (pwsh == null && mode != "--extract")
        {
            MessageBox.Show("Devmenu heeft PowerShell 7 nodig.\n\nInstalleer het met:\nwinget install Microsoft.PowerShell",
                            "Devmenu", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return 1;
        }

        string script;
        try { script = Path.Combine(Extract(), "devmenu.ps1"); if (mode == "--extract") return 0; }   // --extract: for tests
        catch (Exception e)
        {
            MessageBox.Show("Uitpakken mislukt: " + e.Message, "Devmenu", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        ProcessStartInfo psi;
        if (mode == "gui" || mode == "tray")
        {
            psi = new ProcessStartInfo(pwsh, "-NoProfile -WindowStyle Hidden -File " + Quote(script) + (mode == "tray" ? " gui tray" : " gui"));
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
        }
        else
        {
            // Terminal use (cli, status, <key> <action>) opens its own console window.
            var rest = new List<string>();
            if (mode != "cli") foreach (string a in args) rest.Add(Quote(a));
            psi = new ProcessStartInfo(pwsh, "-NoProfile -NoExit -File " + Quote(script) + " " + string.Join(" ", rest.ToArray()));
            psi.UseShellExecute = true;
        }
        // The scripts use this for the "start with Windows" shortcut.
        Environment.SetEnvironmentVariable("DEVMENU_EXE", Application.ExecutablePath);   // inherited by pwsh
        Environment.SetEnvironmentVariable("DEVMENU_VERSION", BuildInfo.Version);         // for the update check
        Process.Start(psi);
        return 0;
    }

    static string Quote(string s) { return "\"" + s.Replace("\"", "\\\"") + "\""; }

    static string FindPwsh()
    {
        var dirs = new List<string>((Environment.GetEnvironmentVariable("PATH") ?? "").Split(';'));
        dirs.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"PowerShell\7"));
        foreach (string d in dirs)
        {
            if (d.Trim().Length == 0) continue;
            try
            {
                string f = Path.Combine(d.Trim(), "pwsh.exe");
                if (File.Exists(f)) return f;
            }
            catch (ArgumentException) { }
        }
        return null;
    }

    // Extracts the embedded scripts once per build and returns the folder.
    static string Extract()
    {
        Assembly asm = Assembly.GetExecutingAssembly();
        var names = new List<string>();
        foreach (string n in asm.GetManifestResourceNames()) if (n.StartsWith(Prefix)) names.Add(n);
        names.Sort(StringComparer.Ordinal);

        // A hash over all resources makes every build land in its own folder, also for test builds.
        string hash;
        using (var sha = SHA256.Create())
        using (var all = new MemoryStream())
        {
            foreach (string n in names)
            {
                byte[] nb = System.Text.Encoding.UTF8.GetBytes(n);
                all.Write(nb, 0, nb.Length);
                using (Stream s = asm.GetManifestResourceStream(n)) s.CopyTo(all);
            }
            hash = BitConverter.ToString(sha.ComputeHash(all.ToArray())).Replace("-", "").Substring(0, 8).ToLowerInvariant();
        }

        string home = Environment.GetEnvironmentVariable("DEVMENU_HOME");
        if (string.IsNullOrEmpty(home)) home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "devmenu");
        string appRoot = Path.Combine(home, "app");
        string dir = Path.Combine(appRoot, BuildInfo.Version + "-" + hash);
        if (File.Exists(Path.Combine(dir, ".complete"))) return dir;

        string tmp = dir + ".tmp-" + Process.GetCurrentProcess().Id;
        foreach (string n in names)
        {
            string target = Path.Combine(tmp, n.Substring(Prefix.Length).Replace('/', Path.DirectorySeparatorChar));
            Directory.CreateDirectory(Path.GetDirectoryName(target));
            using (Stream s = asm.GetManifestResourceStream(n))
            using (FileStream f = File.Create(target)) s.CopyTo(f);
        }
        File.WriteAllText(Path.Combine(tmp, ".complete"), BuildInfo.Version);
        if (Directory.Exists(dir)) Directory.Delete(dir, true);
        Directory.Move(tmp, dir);

        // Remove older builds, but not while a popup runs: its status poller re-reads devlib.ps1 from its own folder.
        if (FindWindow(null, "Devmenu") != IntPtr.Zero) return dir;
        foreach (string old in Directory.GetDirectories(appRoot))
        {
            if (string.Equals(old, dir, StringComparison.OrdinalIgnoreCase)) continue;
            try { Directory.Delete(old, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
        return dir;
    }
}
