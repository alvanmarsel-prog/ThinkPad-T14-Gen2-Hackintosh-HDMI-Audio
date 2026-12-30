"""Run the real filesystem commit routine on synthetic volumes with .NET 8."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

source = (Path(__file__).resolve().parents[1] / 'windows-usb-creator/Program.cs').read_text()
method = source[source.index('        private static void CommitStage'):source.index('        private void ExtractEmbeddedPayload')]
name = next(line for line in source.splitlines() if 'const string Installer =' in line)
with TemporaryDirectory() as tmp:
    project = Path(tmp)
    (project / 'test.csproj').write_text('<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework><OutputType>Exe</OutputType><ImplicitUsings>enable</ImplicitUsings></PropertyGroup></Project>')
    (project / 'Program.cs').write_text('class Test {\n' + name + '\n' + method + """
    static void Main() {
        foreach (bool fail in new [] {false, true}) {
            string root = Path.GetFullPath(fail ? "rollback" : "success");
            string stage = Path.Combine(root, "stage");
            Directory.CreateDirectory(stage);
            File.WriteAllText(Path.Combine(root, Installer), "old");
            File.WriteAllText(Path.Combine(stage, Installer), "new");
            Directory.CreateDirectory(Path.Combine(stage, "EFI/OC"));
            if (fail) File.WriteAllText(Path.Combine(root, "EFI"), "block");
            else {
                Directory.CreateDirectory(Path.Combine(root, "EFI/Microsoft"));
                Directory.CreateDirectory(Path.Combine(root, "EFI/OC"));
            }
            try { CommitStage(root, stage); if (fail) throw new Exception("Expected failure"); }
            catch(IOException) when (fail) {}
            if (File.ReadAllText(Path.Combine(root, Installer)) != (fail ? "old" : "new"))
                throw new Exception("Wrong DMG");
            if (!fail && (!Directory.Exists(Path.Combine(root, "EFI/Microsoft")) ||
                          !Directory.Exists(Path.Combine(root, "EFI/OC"))))
                throw new Exception("Missing EFI folders");
        }
        Console.WriteLine("PASS: preserve Microsoft, replace OC, roll back after simulated failure");
    }
}""")
    subprocess.run(['dotnet', 'run'], cwd=tmp, check=True)
