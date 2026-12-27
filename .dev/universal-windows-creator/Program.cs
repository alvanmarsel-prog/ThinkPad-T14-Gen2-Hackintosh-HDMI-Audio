using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Management;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace UniversalHackintoshCreator
{
    internal sealed class UsbDiskInfo
    {
        public int Index { get; set; }
        public string Model { get; set; }
        public long SizeBytes { get; set; }
        public string DriveLetter { get; set; }
        public double SizeGb => SizeBytes / (1024.0 * 1024.0 * 1024.0);

        public override string ToString()
        {
            string letter = string.IsNullOrEmpty(DriveLetter) ? "Sin letra" : DriveLetter;
            return $"Disco {Index} — {Model} ({SizeGb:F1} GB) [{letter}]";
        }
    }

    internal sealed class MainForm : Form
    {
        private const string SequoiaBoardId = "Mac-7BA5B2D9E42DDD94";
        private const string GenericMlb = "00000000000000000";

        private Label _lblCompatBadge;
        private TextBox _txtHwSummary;
        private ComboBox _cmbUsb;
        private Button _btnRefresh;
        private CheckBox _chkFormat;
        private CheckBox _chkRecovery;
        private CheckBox _chkSmbios;
        private CheckBox _chkMacApp;
        private Button _btnStart;
        private Button _btnExportEfi;
        private Button _btnCancel;
        private ProgressBar _progressBar;
        private Label _lblStatus;
        private TextBox _txtLog;

        private readonly List<UsbDiskInfo> _usbDisks = new List<UsbDiskInfo>();
        private MachineProfile _profile;
        private CancellationTokenSource _cts;
        private bool _isRunning;

        public MainForm()
        {
            Text = "Universal Hackintosh USB Creator v2.0 — 1-Click Auto-EFI (OpenCore 1.0.8)";
            Size = new Size(760, 720);
            MinimumSize = new Size(760, 720);
            MaximumSize = new Size(760, 720);
            StartPosition = FormStartPosition.CenterScreen;
            Font = new Font("Segoe UI", 9.3f, FontStyle.Regular);
            BackColor = Color.FromArgb(245, 247, 251);

            BuildUi();
            Load += (s, e) =>
            {
                ScanHardwareAndPopulateUi();
                RefreshUsbList();
            };
            FormClosing += (s, e) =>
            {
                if (_isRunning)
                {
                    if (MessageBox.Show("Hay una operación en curso. ¿Seguro que deseas cancelar?",
                        "En curso", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) == DialogResult.No)
                    {
                        e.Cancel = true;
                        return;
                    }
                    _cts?.Cancel();
                }
            };
        }

        private void BuildUi()
        {
            var header = new Panel
            {
                Location = new Point(0, 0),
                Size = new Size(760, 72),
                BackColor = Color.FromArgb(16, 24, 40)
            };
            header.Controls.Add(new Label
            {
                Text = "Universal Hackintosh Creator v2.0 — Auto-Detección + EFI a Medida",
                Location = new Point(18, 12),
                Size = new Size(710, 26),
                Font = new Font("Segoe UI", 13.5f, FontStyle.Bold),
                ForeColor = Color.White
            });
            header.Controls.Add(new Label
            {
                Text = "Intel 6ª–14ª Gen  •  OpenCore 1.0.8  •  WhateverGreen / WhateverXe (Audio HDMI + HEVC + VP9)  •  OpenUSB4 TB4",
                Location = new Point(20, 42),
                Size = new Size(710, 20),
                Font = new Font("Segoe UI", 9.0f, FontStyle.Regular),
                ForeColor = Color.FromArgb(180, 204, 232)
            });
            Controls.Add(header);

            // 1. Hardware auto-detection card
            var grpHw = new GroupBox
            {
                Text = "1. Hardware detectado automáticamente en esta PC",
                Location = new Point(16, 82),
                Size = new Size(712, 162),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold)
            };
            _lblCompatBadge = new Label
            {
                Text = "Analizando hardware...",
                Location = new Point(14, 24),
                Size = new Size(684, 22),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold),
                ForeColor = Color.FromArgb(0, 102, 204)
            };
            _txtHwSummary = new TextBox
            {
                Location = new Point(14, 48),
                Size = new Size(684, 102),
                Multiline = true,
                ReadOnly = true,
                ScrollBars = ScrollBars.Vertical,
                Font = new Font("Consolas", 8.6f, FontStyle.Regular),
                BackColor = Color.White,
                ForeColor = Color.FromArgb(30, 38, 52)
            };
            grpHw.Controls.Add(_lblCompatBadge);
            grpHw.Controls.Add(_txtHwSummary);
            Controls.Add(grpHw);

            // 2. USB picker
            var grpUsb = new GroupBox
            {
                Text = "2. Selecciona tu memoria USB (solo discos USB externos)",
                Location = new Point(16, 252),
                Size = new Size(712, 68),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold)
            };
            _cmbUsb = new ComboBox
            {
                Location = new Point(14, 27),
                Size = new Size(572, 28),
                DropDownStyle = ComboBoxStyle.DropDownList,
                Font = new Font("Segoe UI", 9.3f, FontStyle.Regular)
            };
            _btnRefresh = new Button
            {
                Text = "Refrescar",
                Location = new Point(596, 26),
                Size = new Size(102, 28),
                Font = new Font("Segoe UI", 9f, FontStyle.Regular)
            };
            _btnRefresh.Click += (s, e) => RefreshUsbList();
            grpUsb.Controls.Add(_cmbUsb);
            grpUsb.Controls.Add(_btnRefresh);
            Controls.Add(grpUsb);

            // 3. Automatic options
            var grpOpts = new GroupBox
            {
                Text = "3. Automatización completa (OpenCore 1.0.8 + Dortania + macOS Sequoia)",
                Location = new Point(16, 328),
                Size = new Size(712, 124),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold)
            };
            _chkFormat = new CheckBox
            {
                Text = "Formatear USB en GPT + FAT32 (MACINSTALL; partición 16 GB UEFI en USBs > 28 GB)",
                Location = new Point(16, 24), Size = new Size(680, 22), Checked = true,
                Font = new Font("Segoe UI", 9.1f, FontStyle.Regular)
            };
            _chkRecovery = new CheckBox
            {
                Text = "Descargar macOS Sequoia 15.8.x oficial desde Apple (~750 MB)",
                Location = new Point(16, 48), Size = new Size(680, 22), Checked = true,
                Font = new Font("Segoe UI", 9.1f, FontStyle.Regular)
            };
            _chkSmbios = new CheckBox
            {
                Text = "Generar SMBIOS único automáticamente (macserial.exe) + validar con ocvalidate 1.0.8",
                Location = new Point(16, 72), Size = new Size(680, 22), Checked = true,
                Font = new Font("Segoe UI", 9.1f, FontStyle.Regular)
            };
            _chkMacApp = new CheckBox
            {
                Text = "Incluir app nativa 'Universal Hackintosh Installer.app' + machine-profile.json en el USB",
                Location = new Point(16, 96), Size = new Size(680, 22), Checked = true,
                Font = new Font("Segoe UI", 9.1f, FontStyle.Regular)
            };
            grpOpts.Controls.AddRange(new Control[] { _chkFormat, _chkRecovery, _chkSmbios, _chkMacApp });
            Controls.Add(grpOpts);

            // Action buttons
            _btnStart = new Button
            {
                Text = "Crear USB Universal Personalizado (1 Clic)",
                Location = new Point(16, 462),
                Size = new Size(412, 42),
                BackColor = Color.FromArgb(0, 112, 210),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat,
                Font = new Font("Segoe UI", 10.5f, FontStyle.Bold),
                Cursor = Cursors.Hand
            };
            _btnStart.FlatAppearance.BorderSize = 0;
            _btnStart.Click += async (s, e) => await RunUsbBuildAsync(false);

            _btnExportEfi = new Button
            {
                Text = "Solo Exportar EFI",
                Location = new Point(438, 462),
                Size = new Size(162, 42),
                Font = new Font("Segoe UI", 9.3f, FontStyle.Bold)
            };
            _btnExportEfi.Click += async (s, e) => await RunUsbBuildAsync(true);

            _btnCancel = new Button
            {
                Text = "Cancelar",
                Location = new Point(610, 462),
                Size = new Size(118, 42),
                Enabled = false
            };
            _btnCancel.Click += (s, e) => { _cts?.Cancel(); Log("[AVISO] Cancelando..."); };

            Controls.AddRange(new Control[] { _btnStart, _btnExportEfi, _btnCancel });

            _lblStatus = new Label
            {
                Text = "Listo. Conecta tu USB y pulsa el botón azul para generar tu EFI y USB personalizado.",
                Location = new Point(16, 512),
                Size = new Size(712, 20),
                Font = new Font("Segoe UI", 9f, FontStyle.Bold),
                ForeColor = Color.FromArgb(35, 45, 65)
            };
            _progressBar = new ProgressBar
            {
                Location = new Point(16, 534),
                Size = new Size(712, 18),
                Minimum = 0, Maximum = 100
            };
            _txtLog = new TextBox
            {
                Location = new Point(16, 560),
                Size = new Size(712, 112),
                Multiline = true,
                ReadOnly = true,
                ScrollBars = ScrollBars.Vertical,
                Font = new Font("Consolas", 8.5f, FontStyle.Regular),
                BackColor = Color.FromArgb(18, 22, 28),
                ForeColor = Color.FromArgb(220, 232, 245)
            };
            Controls.AddRange(new Control[] { _lblStatus, _progressBar, _txtLog });
        }

        private void ScanHardwareAndPopulateUi()
        {
            _profile = HardwareScanner.ScanThisMachine(Log);
            var sb = new StringBuilder();
            sb.AppendLine($"Equipo     : {_profile.Manufacturer} {_profile.Model} ({(_profile.IsLaptop ? "Laptop" : "Desktop/Mini-PC")}) [Pack: {_profile.OemPack}]");
            sb.AppendLine($"Procesador : {_profile.CpuName} -> {_profile.CpuGenerationLabel} | SMBIOS: {_profile.RecommendedSmbios}");
            sb.AppendLine($"Gráficos   : {_profile.GraphicsDriver} | Intel iGPU: {(_profile.HasIntelIgpu ? _profile.IntelIgpuName : "No")} | AMD: {(_profile.HasSupportedAmdDgpu ? _profile.AmdDgpuName : "No")}");
            sb.AppendLine($"Audio/Red  : {_profile.AudioCodecName} (layout={_profile.AudioLayoutId}) | Wi-Fi: {_profile.WifiType} | LAN: {_profile.EthernetDriver}");
            sb.AppendLine($"Periféricos: Touchpad={_profile.TouchpadBus} | TB4/USB4={(_profile.HasThunderbolt4Nhi ? "OpenUSB4 Activo" : "No")} | S3 BIOS={(_profile.SupportsS3Sleep ? "Sí" : "Solo S0ix")}");
            foreach (var n in _profile.Notes) sb.AppendLine($"  [INFO] {n}");
            foreach (var w in _profile.Warnings) sb.AppendLine($"  [AVISO] {w}");
            _txtHwSummary.Text = sb.ToString();

            if (_profile.CompatibilityLevel == "COMPATIBLE")
            {
                _lblCompatBadge.Text = "✅ HARDWARE 100 % COMPATIBLE — Listo para generación automática en 1 clic";
                _lblCompatBadge.ForeColor = Color.FromArgb(16, 128, 60);
            }
            else if (_profile.CompatibilityLevel == "WARNING")
            {
                _lblCompatBadge.Text = "⚠️ COMPATIBLE CON AVISOS — Revisa las notas detectadas abajo";
                _lblCompatBadge.ForeColor = Color.FromArgb(180, 105, 0);
            }
            else
            {
                _lblCompatBadge.Text = "❌ CPU NO SOPORTADO AUTOMÁTICAMENTE (requiere Intel 6ª–14ª Gen)";
                _lblCompatBadge.ForeColor = Color.FromArgb(190, 30, 30);
            }
        }

        private void Log(string msg)
        {
            if (InvokeRequired) { BeginInvoke(new Action<string>(Log), msg); return; }
            _txtLog.AppendText($"[{DateTime.Now:HH:mm:ss}] {msg}{Environment.NewLine}");
        }

        private void SetProgress(int pct, string status)
        {
            if (InvokeRequired) { BeginInvoke(new Action<int, string>(SetProgress), pct, status); return; }
            _progressBar.Value = Math.Max(0, Math.Min(100, pct));
            _lblStatus.Text = status;
        }

        private void SetUiEnabled(bool en)
        {
            if (InvokeRequired) { BeginInvoke(new Action<bool>(SetUiEnabled), en); return; }
            _isRunning = !en;
            _cmbUsb.Enabled = en;
            _btnRefresh.Enabled = en;
            _chkFormat.Enabled = en;
            _chkRecovery.Enabled = en;
            _chkSmbios.Enabled = en;
            _chkMacApp.Enabled = en;
            bool okCpu = _profile != null && _profile.CompatibilityLevel != "UNSUPPORTED";
            _btnStart.Enabled = en && okCpu && _usbDisks.Count > 0;
            _btnExportEfi.Enabled = en && okCpu;
            _btnCancel.Enabled = !en;
        }

        private void RefreshUsbList()
        {
            _usbDisks.Clear();
            _cmbUsb.Items.Clear();
            try
            {
                using (var s = new ManagementObjectSearcher("SELECT Index, Model, Size, InterfaceType, MediaType FROM Win32_DiskDrive"))
                {
                    foreach (ManagementObject drive in s.Get())
                    {
                        string iface = Convert.ToString(drive["InterfaceType"]) ?? "";
                        string media = Convert.ToString(drive["MediaType"]) ?? "";
                        if (!iface.Equals("USB", StringComparison.OrdinalIgnoreCase) &&
                            media.IndexOf("Removable", StringComparison.OrdinalIgnoreCase) < 0) continue;
                        long size = drive["Size"] != null ? Convert.ToInt64(drive["Size"]) : 0;
                        if (size < 1800L * 1024 * 1024) continue;
                        int idx = Convert.ToInt32(drive["Index"]);
                        var info = new UsbDiskInfo
                        {
                            Index = idx,
                            Model = (Convert.ToString(drive["Model"]) ?? "USB").Trim(),
                            SizeBytes = size,
                            DriveLetter = FindDriveLetterForDisk(idx)
                        };
                        _usbDisks.Add(info);
                        _cmbUsb.Items.Add(info);
                    }
                }
            }
            catch (Exception ex) { Log("[ERROR] Listando USBs: " + ex.Message); }

            if (_usbDisks.Count > 0) _cmbUsb.SelectedIndex = 0;
            else { _cmbUsb.Items.Add("No se detectó memoria USB — conecta una y pulsa Refrescar"); _cmbUsb.SelectedIndex = 0; }
            SetUiEnabled(true);
        }

        private static string FindDriveLetterForDisk(int diskIndex)
        {
            try
            {
                using (var ps = new ManagementObjectSearcher($"ASSOCIATORS OF {{Win32_DiskDrive.DeviceID='\\\\.\\PHYSICALDRIVE{diskIndex}'}} WHERE AssocClass=Win32_DiskDriveToDiskPartition"))
                {
                    foreach (ManagementObject part in ps.Get())
                    {
                        string pid = Convert.ToString(part["DeviceID"]);
                        using (var ls = new ManagementObjectSearcher($"ASSOCIATORS OF {{Win32_DiskPartition.DeviceID='{pid}'}} WHERE AssocClass=Win32_LogicalDiskToPartition"))
                        {
                            foreach (ManagementObject ld in ls.Get())
                            {
                                string devId = Convert.ToString(ld["DeviceID"]);
                                if (!string.IsNullOrEmpty(devId)) return devId + "\\";
                            }
                        }
                    }
                }
            }
            catch { }
            return "";
        }

        private async Task RunUsbBuildAsync(bool exportOnly)
        {
            if (Assembly.GetExecutingAssembly().GetManifestResourceStream("payload-universal.zip") == null)
            {
                MessageBox.Show("Falta payload-universal.zip embebido. Descarga el release oficial de GitHub.", "Error", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }

            string targetRoot = "";
            UsbDiskInfo disk = null;
            if (exportOnly)
            {
                using (var fbd = new FolderBrowserDialog { Description = "Elige la carpeta donde exportar el EFI personalizado + machine-profile.json" })
                {
                    if (fbd.ShowDialog() != DialogResult.OK) return;
                    targetRoot = fbd.SelectedPath;
                }
            }
            else
            {
                if (_cmbUsb.SelectedIndex < 0 || _cmbUsb.SelectedIndex >= _usbDisks.Count) return;
                disk = _usbDisks[_cmbUsb.SelectedIndex];
                string msg = _chkFormat.Checked
                    ? $"Se borrarán TODOS los datos de:\n  {disk}\n\nSe generará un EFI OpenCore 1.0.8 personalizado para {_profile.CpuGenerationLabel} ({_profile.RecommendedSmbios}) y se preparará el USB completo.\n\n¿Continuar?"
                    : $"Se actualizará el EFI personalizado en {disk} sin formatear.\n\n¿Continuar?";
                if (MessageBox.Show(msg, "Confirmar", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes) return;
                targetRoot = disk.DriveLetter;
            }

            SetUiEnabled(false);
            _cts = new CancellationTokenSource();
            var ct = _cts.Token;
            string tempDir = Path.Combine(Path.GetTempPath(), "uni-hack-" + Guid.NewGuid().ToString("N").Substring(0, 8));

            try
            {
                Directory.CreateDirectory(tempDir);

                if (!exportOnly && _chkFormat.Checked)
                {
                    SetProgress(6, "Paso 1/5: Formateando USB en GPT + FAT32 (MACINSTALL)...");
                    targetRoot = await Task.Run(() => FormatUsbDisk(disk, ct), ct);
                    Log($"[OK] USB formateado en {targetRoot}");
                }

                SetProgress(15, "Paso 2/5: Extrayendo biblioteca universal OpenCore 1.0.8 + kexts + SSDTs...");
                await Task.Run(() =>
                {
                    using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload-universal.zip"))
                    using (var z = new ZipArchive(s, ZipArchiveMode.Read))
                        z.ExtractToDirectory(tempDir);
                }, ct);

                SetProgress(35, $"Paso 3/5: Compilando EFI personalizado para {_profile.CpuGenerationLabel}...");
                string efiOut = Path.Combine(targetRoot, "EFI");
                if (Directory.Exists(efiOut))
                    Directory.Move(efiOut, Path.Combine(targetRoot, "EFI.backup-" + DateTime.Now.ToString("yyyyMMdd-HHmmss")));

                string serial = await Task.Run(() => OpenCoreBuilder.BuildPersonalizedEfi(
                    _profile,
                    tempDir,
                    efiOut,
                    Path.Combine(tempDir, "tools", "macserial.exe"),
                    Path.Combine(tempDir, "tools", "ocvalidate.exe"),
                    _chkSmbios.Checked,
                    Log), ct);

                // Save machine-profile.json inside EFI/OC and USB root
                string profJson = _profile.ToJson();
                File.WriteAllText(Path.Combine(efiOut, "OC", "machine-profile.json"), profJson, new UTF8Encoding(false));
                File.WriteAllText(Path.Combine(targetRoot, "machine-profile.json"), profJson, new UTF8Encoding(false));

                // For USB first-boot install: if WhateverXe is used, make config-install.plist active as config.plist
                // and preserve full daily config as config-acelerado.plist (macOS app switches it automatically!)
                if (!exportOnly && _profile.RequiresGraphicsRootPatch)
                {
                    string ocDir = Path.Combine(efiOut, "OC");
                    File.Copy(Path.Combine(ocDir, "config.plist"), Path.Combine(ocDir, "config-acelerado.plist"), true);
                    File.Copy(Path.Combine(ocDir, "config-install.plist"), Path.Combine(ocDir, "config.plist"), true);
                    Log("[OK] Activado config-install.plist (VESA seguro) en el USB; config-acelerado.plist listo para Fase 1 en macOS.");
                }

                // Copy Universal macOS .app + embed the generated EFI + machine-profile.json inside it!
                if (_chkMacApp.Checked)
                {
                    SetProgress(50, "Paso 4/5: Copiando app nativa 'Universal Hackintosh Installer.app'...");
                    string appSrc = Path.Combine(tempDir, "Universal Hackintosh Installer.app");
                    string appDst = Path.Combine(targetRoot, "Universal Hackintosh Installer.app");
                    if (Directory.Exists(appSrc))
                    {
                        if (Directory.Exists(appDst)) Directory.Delete(appDst, true);
                        await Task.Run(() =>
                        {
                            CopyDir(appSrc, appDst);
                            string resEfi = Path.Combine(appDst, "Contents", "Resources", "GeneratedEFI");
                            CopyDir(efiOut, resEfi);
                            // Ensure GeneratedEFI/OC/config.plist is always the FULL daily accelerated config
                            string accelSrc = Path.Combine(efiOut, "OC", "config-acelerado.plist");
                            if (File.Exists(accelSrc))
                                File.Copy(accelSrc, Path.Combine(resEfi, "OC", "config.plist"), true);
                            File.WriteAllText(Path.Combine(appDst, "Contents", "Resources", "machine-profile.json"), profJson, new UTF8Encoding(false));
                        }, ct);
                        Log("[OK] App nativa de macOS lista en el USB con tu EFI personalizado embebido.");
                    }
                }

                if (!exportOnly && _chkRecovery.Checked)
                {
                    SetProgress(55, "Paso 5/5: Descargando macOS Sequoia 15.8.x desde Apple...");
                    await DownloadSequoiaRecoveryAsync(targetRoot, ct);
                }

                SetProgress(100, "¡COMPLETADO CON ÉXITO!");
                MessageBox.Show(
                    $"¡Listo en {targetRoot}!\n\n" +
                    $"Perfil: {_profile.CpuGenerationLabel} | SMBIOS: {_profile.RecommendedSmbios} ({serial})\n" +
                    $"Gráficos: {_profile.GraphicsDriver} | Audio: {_profile.AudioCodecName} (layout {_profile.AudioLayoutId})\n" +
                    $"Thunderbolt 4: {(_profile.HasThunderbolt4Nhi ? "OpenUSB4 incluido" : "No detectado")}\n\n" +
                    "Al entrar en macOS, abre el USB y haz doble clic en 'Universal Hackintosh Installer.app'.",
                    "¡EFI Universal Listo!", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            catch (OperationCanceledException)
            {
                SetProgress(0, "Cancelado por el usuario.");
                Log("[CANCELADO]");
            }
            catch (Exception ex)
            {
                SetProgress(0, "Error en el proceso.");
                Log("[ERROR] " + ex.Message);
                MessageBox.Show("Error:\n\n" + ex.Message, "Error", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally
            {
                try { if (Directory.Exists(tempDir)) Directory.Delete(tempDir, true); } catch { }
                SetUiEnabled(true);
                if (!exportOnly) RefreshUsbList();
            }
        }

        private string FormatUsbDisk(UsbDiskInfo disk, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            bool limit = disk.SizeBytes > 28L * 1024 * 1024 * 1024;
            string partCmd = limit ? "create partition primary size=16384" : "create partition primary";
            string scriptPath = Path.Combine(Path.GetTempPath(), "uni_dp_" + Guid.NewGuid().ToString("N") + ".txt");
            File.WriteAllText(scriptPath, $"select disk {disk.Index}\r\nclean\r\nconvert gpt\r\n{partCmd}\r\nformat fs=fat32 quick label=\"MACINSTALL\"\r\nassign\r\nexit\r\n", Encoding.ASCII);
            try
            {
                using (var proc = Process.Start(new ProcessStartInfo { FileName = "diskpart.exe", Arguments = $"/s \"{scriptPath}\"", UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true, CreateNoWindow = true }))
                {
                    string o = proc.StandardOutput.ReadToEnd() + proc.StandardError.ReadToEnd();
                    proc.WaitForExit();
                    if (proc.ExitCode != 0) throw new Exception("diskpart falló:\n" + o);
                }
            }
            finally { try { File.Delete(scriptPath); } catch { } }

            for (int i = 0; i < 24; i++)
            {
                ct.ThrowIfCancellationRequested();
                Thread.Sleep(500);
                string l = FindDriveLetterForDisk(disk.Index);
                if (!string.IsNullOrEmpty(l) && Directory.Exists(l)) return l;
            }
            throw new Exception("Windows no asignó letra al USB tras formatear. Reconéctalo.");
        }

        private static void CopyDir(string src, string dst)
        {
            Directory.CreateDirectory(dst);
            foreach (string f in Directory.GetFiles(src))
            {
                if (Path.GetFileName(f).StartsWith("._")) continue;
                File.Copy(f, Path.Combine(dst, Path.GetFileName(f)), true);
            }
            foreach (string d in Directory.GetDirectories(src))
                CopyDir(d, Path.Combine(dst, Path.GetFileName(d)));
        }

        private static string RandomHexUpper(int chars)
        {
            byte[] b = new byte[(chars + 1) / 2];
            using (var r = RandomNumberGenerator.Create()) r.GetBytes(b);
            return BitConverter.ToString(b).Replace("-", "").Substring(0, chars);
        }

        private async Task DownloadSequoiaRecoveryAsync(string usbRoot, CancellationToken ct)
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;
            string cookie = await Task.Run(() =>
            {
                var req = (HttpWebRequest)WebRequest.Create("http://osrecovery.apple.com/");
                req.UserAgent = "InternetRecovery/1.0";
                req.KeepAlive = false;
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    foreach (string h in resp.Headers.GetValues("Set-Cookie") ?? new string[0])
                        foreach (string p in h.Split(new[] { "; ", ";", "," }, StringSplitOptions.RemoveEmptyEntries))
                            if (p.Trim().StartsWith("session=", StringComparison.OrdinalIgnoreCase)) return p.Trim();
                    throw new Exception("Apple no devolvió cookie de sesión.");
                }
            }, ct);

            var info = await Task.Run(() =>
            {
                byte[] body = Encoding.ASCII.GetBytes($"cid={RandomHexUpper(16)}\nsn={GenericMlb}\nbid={SequoiaBoardId}\nk={RandomHexUpper(64)}\nfg={RandomHexUpper(64)}\nos=latest");
                var req = (HttpWebRequest)WebRequest.Create("http://osrecovery.apple.com/InstallationPayload/RecoveryImage");
                req.Method = "POST";
                req.UserAgent = "InternetRecovery/1.0";
                req.ContentType = "text/plain";
                req.Headers.Add("Cookie", cookie);
                req.ContentLength = body.Length;
                using (var s = req.GetRequestStream()) s.Write(body, 0, body.Length);
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var sr = new StreamReader(resp.GetResponseStream()))
                {
                    var d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    string line;
                    while ((line = sr.ReadLine()) != null)
                    {
                        int i = line.IndexOf(':');
                        if (i > 0) d[line.Substring(0, i).Trim()] = line.Substring(i + 1).Trim();
                    }
                    return d;
                }
            }, ct);

            string bootDir = Path.Combine(usbRoot, "com.apple.recovery.boot");
            Directory.CreateDirectory(bootDir);
            await DownloadFileAsync(info["CU"], info["CT"], Path.Combine(bootDir, "BaseSystem.chunklist"), 56, 58, ct);
            await DownloadFileAsync(info["AU"], info["AT"], Path.Combine(bootDir, "BaseSystem.dmg"), 58, 99, ct);
            Log("[OK] macOS Sequoia 15.8.x Recovery descargado.");
        }

        private async Task DownloadFileAsync(string url, string token, string destPath, int pctStart, int pctEnd, CancellationToken ct)
        {
            await Task.Run(() =>
            {
                var req = (HttpWebRequest)WebRequest.Create(url);
                req.UserAgent = "InternetRecovery/1.0";
                if (!string.IsNullOrEmpty(token)) req.Headers.Add("Cookie", "AssetToken=" + token);
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var rs = resp.GetResponseStream())
                using (var fs = new FileStream(destPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
                {
                    long total = resp.ContentLength, read = 0;
                    byte[] buf = new byte[65536];
                    int n;
                    var sw = Stopwatch.StartNew();
                    while ((n = rs.Read(buf, 0, buf.Length)) > 0)
                    {
                        ct.ThrowIfCancellationRequested();
                        fs.Write(buf, 0, n);
                        read += n;
                        if (sw.ElapsedMilliseconds > 400 && total > 0)
                        {
                            int pct = pctStart + (int)((pctEnd - pctStart) * (double)read / total);
                            SetProgress(pct, $"Descargando {Path.GetFileName(destPath)}: {read / 1048576.0:F1} / {total / 1048576.0:F1} MB");
                            sw.Restart();
                        }
                    }
                }
            }, ct);
        }

        [STAThread]
        private static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }
}
