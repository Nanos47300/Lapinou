using System;
using System.IO;
using System.Diagnostics;
using System.Threading;
using System.Security.Principal;

static class LapinouLauncher {
    static readonly string Root = AppDomain.CurrentDomain.BaseDirectory;
    static string FileAt(string name) { return Path.Combine(Root, name); }
    static string Session() {
        using (var id = WindowsIdentity.GetCurrent())
            foreach (var group in id.Groups)
                if (group.Value.StartsWith("S-1-5-5-")) return group.Value;
        return "unknown";
    }
    static int Main(string[] args) {
        bool auto = args.Length == 1 && args[0] == "/auto";
        string test = Environment.GetEnvironmentVariable("LAPINOU_TEST_ID");
        string prefix = @"Local\" + (String.IsNullOrEmpty(test) ? "" : "Test" + test);
        try {
            bool first;
            using (var m = new Mutex(true, prefix+"LapinouStartup47", out first)) {
                if (!first) return 0;
                string stop = FileAt("pause-session.txt");
                if (auto && File.Exists(stop) && File.ReadAllText(stop) == Session()) return 0;
                if (!auto && File.Exists(stop)) File.Delete(stop);
                EventWaitHandle evt;
                if (EventWaitHandle.TryOpenExisting(prefix+"LapinouShowV3",out evt)) {
                    using(evt) { if (!auto) evt.Set(); }
                    return 0;
                }
                Mutex installing;
                if (Mutex.TryOpenExisting(prefix+"LapinouInstallation47", out installing)) {
                    installing.Dispose();
                    return 0;
                }
                string retry = FileAt("demarrage.retry");
                int failures=0;
                if (File.Exists(retry)) {
                    int.TryParse(File.ReadAllText(retry),out failures);
                    if (auto && DateTime.UtcNow < File.GetLastWriteTimeUtc(retry).AddSeconds(
                        Math.Min(900, 30*Math.Pow(2,Math.Max(0,failures-1))))) return 0;
                }
                File.WriteAllText(retry,Math.Min(6, failures+1).ToString());
                string name=prefix+"LapinouReady"+Guid.NewGuid().ToString("N");
                using(var ready=new EventWaitHandle(false,EventResetMode.AutoReset,name)) {
                    bool legacy = !File.Exists(FileAt("Lapinou-Processus.ps1"));
                    var psi = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),
                        "-NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File \""+FileAt("Lapinou-Interface.ps1")+"\""+(legacy?"":" -ReadyEvent "+name+(auto?" -Background":"")));
                    psi.WorkingDirectory=Root;
                    psi.UseShellExecute=false;
                    psi.CreateNoWindow=true;
                    using (var p=Process.Start(psi)) {
                        if(legacy) { File.Delete(retry);return 0; }
                        for(int i=0;i<120 && !p.HasExited;i++){
                            if (ready.WaitOne(250)) { File.Delete(retry);return 0; }
                        }
                    }
                }
                throw new Exception("Interface non confirmee");
            }
        } catch(Exception e) {
            try {File.AppendAllText(FileAt("surveillance.log"),DateTime.Now.ToString("s")+" Lanceur : "+e.Message+Environment.NewLine);} catch {}
            return 1;
        }
    }
}
