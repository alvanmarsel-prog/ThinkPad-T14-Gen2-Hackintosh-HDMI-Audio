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
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace ThinkPadT14Metal3UsbCreator
{
    internal sealed class UsbDiskInfo
    {
        public string DeviceId { get; set; }
        public int Index { get; set; }
        public string Model { get; set; }
        public long SizeBytes { get; set; }
        public string InterfaceType { get; set; }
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
        // Board-ID oficial de OpenCorePkg (iMacPro1,1) que descarga exclusivamente macOS Sequoia 15.8.x
        private const string SequoiaBoardId = "Mac-7BA5B2D9E42DDD94";
        private const string GenericMlb = "00000000000000000";

        private ComboBox _cmbUsb;
        private Button _btnRefresh;
        private CheckBox _chkFormat;
        private CheckBox _chkDownloadRecovery;
        private CheckBox _chkGenSmbios;
        private CheckBox _chkCopyPostInstall;
        private Button _btnStart;
        private Button _btnCancel;
        private ProgressBar _progressBar;
        private Label _lblStatus;
        private TextBox _txtLog;

        private readonly List<UsbDiskInfo> _usbDisks = new List<UsbDiskInfo>();
        private CancellationTokenSource _cts;
        private bool _isRunning;

        public MainForm()
        {
            Text = "ThinkPad T14 Gen 2 Intel — Creador USB Metal 3 Edition (v4.1.0)";
            Size = new Size(700, 610);
            MinimumSize = new Size(700, 610);
            MaximumSize = new Size(700, 610);
            StartPosition = FormStartPosition.CenterScreen;
            Font = new Font("Segoe UI", 9.5f, FontStyle.Regular);
            BackColor = Color.FromArgb(248, 249, 252);

            BuildUi();
            Load += (s, e) => RefreshUsbList();
            FormClosing += (s, e) =>
            {
                if (_isRunning)
                {
                    var res = MessageBox.Show(
                        "Hay una operación en curso. ¿Seguro que deseas cancelar y salir?",
                        "Operación en curso",
                        MessageBoxButtons.YesNo,
                        MessageBoxIcon.Warning);
                    if (res == DialogResult.No)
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
            // Encabezado
            var headerPanel = new Panel
            {
                Location = new Point(0, 0),
                Size = new Size(700, 74),
                BackColor = Color.FromArgb(22, 33, 52)
            };
            headerPanel.Controls.Add(new Label
            {
                Text = "ThinkPad T14 Gen 2 — Metal 3 Edition (macOS Sequoia 15.8.x)",
                Location = new Point(18, 12),
                Size = new Size(650, 26),
                Font = new Font("Segoe UI", 13.5f, FontStyle.Bold),
                ForeColor = Color.White
            });
            headerPanel.Controls.Add(new Label
            {
                Text = "OpenCore 1.0.8  •  WhateverXe 0.9.0 (Audio HDMI + Hotplug)  •  Todo en un solo clic",
                Location = new Point(20, 42),
                Size = new Size(640, 20),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Regular),
                ForeColor = Color.FromArgb(190, 210, 235)
            });
            Controls.Add(headerPanel);

            // Paso 1: Selector de USB
            var grpUsb = new GroupBox
            {
                Text = "1. Selecciona tu memoria USB (solo se muestran discos USB externos por seguridad)",
                Location = new Point(16, 86),
                Size = new Size(652, 74),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold)
            };
            _cmbUsb = new ComboBox
            {
                Location = new Point(14, 30),
                Size = new Size(512, 28),
                DropDownStyle = ComboBoxStyle.DropDownList,
                Font = new Font("Segoe UI", 9.5f, FontStyle.Regular)
            };
            _btnRefresh = new Button
            {
                Text = "Refrescar",
                Location = new Point(536, 28),
                Size = new Size(102, 28),
                Font = new Font("Segoe UI", 9f, FontStyle.Regular)
            };
            _btnRefresh.Click += (s, e) => RefreshUsbList();
            grpUsb.Controls.Add(_cmbUsb);
            grpUsb.Controls.Add(_btnRefresh);
            Controls.Add(grpUsb);

            // Paso 2: Opciones automáticas
            var grpOpts = new GroupBox
            {
                Text = "2. Qué preparará automáticamente en el USB",
                Location = new Point(16, 170),
                Size = new Size(652, 134),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold)
            };
            _chkFormat = new CheckBox
            {
                Text = "Formatear USB en GPT + FAT32 (borra todo el USB; usa 16 GB FAT32 en USBs > 28 GB)",
                Location = new Point(16, 26),
                Size = new Size(620, 22),
                Checked = false,
                Font = new Font("Segoe UI", 9.2f, FontStyle.Regular)
            };
            _chkDownloadRecovery = new CheckBox
            {
                Text = "Descargar imagen oficial de macOS Sequoia 15.8.x desde Apple (~750 MB)",
                Location = new Point(16, 51),
                Size = new Size(620, 22),
                Checked = true,
                Font = new Font("Segoe UI", 9.2f, FontStyle.Regular)
            };
            _chkGenSmbios = new CheckBox
            {
                Text = "Generar SMBIOS único MacBookPro16,2 automáticamente (macserial.exe + ocvalidate.exe)",
                Location = new Point(16, 76),
                Size = new Size(620, 22),
                Checked = true,
                Font = new Font("Segoe UI", 9.2f, FontStyle.Regular)
            };
            _chkCopyPostInstall = new CheckBox
            {
                Text = "Incluir el DMG de instalación Metal 3 en el USB (1 clic en macOS)",
                Location = new Point(16, 101),
                Size = new Size(620, 22),
                Checked = true,
                Font = new Font("Segoe UI", 9.2f, FontStyle.Regular)
            };
            grpOpts.Controls.Add(_chkFormat);
            grpOpts.Controls.Add(_chkDownloadRecovery);
            grpOpts.Controls.Add(_chkGenSmbios);
            grpOpts.Controls.Add(_chkCopyPostInstall);
            Controls.Add(grpOpts);

            // Botones principales
            _btnStart = new Button
            {
                Text = "Preparar USB Completo Automáticamente",
                Location = new Point(16, 314),
                Size = new Size(518, 40),
                BackColor = Color.FromArgb(0, 112, 210),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat,
                Font = new Font("Segoe UI", 10.5f, FontStyle.Bold),
                Cursor = Cursors.Hand
            };
            _btnStart.FlatAppearance.BorderSize = 0;
            _btnStart.Click += async (s, e) => await StartWorkflowAsync();

            _btnCancel = new Button
            {
                Text = "Cancelar",
                Location = new Point(546, 314),
                Size = new Size(122, 40),
                Enabled = false,
                Font = new Font("Segoe UI", 9.5f, FontStyle.Regular)
            };
            _btnCancel.Click += (s, e) =>
            {
                _cts?.Cancel();
                Log("[AVISO] Solicitando cancelación...");
            };
            Controls.Add(_btnStart);
            Controls.Add(_btnCancel);

            // Progreso
            _lblStatus = new Label
            {
                Text = "Listo. Conecta una memoria USB (mínimo 4 GB) y pulsa 'Preparar USB Completo'.",
                Location = new Point(16, 364),
                Size = new Size(652, 20),
                Font = new Font("Segoe UI", 9f, FontStyle.Bold),
                ForeColor = Color.FromArgb(40, 50, 70)
            };
            _progressBar = new ProgressBar
            {
                Location = new Point(16, 386),
                Size = new Size(652, 20),
                Minimum = 0,
                Maximum = 100,
                Style = ProgressBarStyle.Continuous
            };
            Controls.Add(_lblStatus);
            Controls.Add(_progressBar);

            // Registro en vivo
            _txtLog = new TextBox
            {
                Location = new Point(16, 416),
                Size = new Size(652, 144),
                Multiline = true,
                ReadOnly = true,
                ScrollBars = ScrollBars.Vertical,
                Font = new Font("Consolas", 8.8f, FontStyle.Regular),
                BackColor = Color.FromArgb(20, 24, 30),
                ForeColor = Color.FromArgb(225, 235, 245)
            };
            Controls.Add(_txtLog);
        }

        private void Log(string msg)
        {
            if (InvokeRequired)
            {
                BeginInvoke(new Action<string>(Log), msg);
                return;
            }
            _txtLog.AppendText($"[{DateTime.Now:HH:mm:ss}] {msg}{Environment.NewLine}");
        }

        private void SetProgress(int percent, string status)
        {
            if (InvokeRequired)
            {
                BeginInvoke(new Action<int, string>(SetProgress), percent, status);
                return;
            }
            _progressBar.Value = Math.Max(0, Math.Min(100, percent));
            _lblStatus.Text = status;
        }

        private void SetControlsEnabled(bool enabled)
        {
            if (InvokeRequired)
            {
                BeginInvoke(new Action<bool>(SetControlsEnabled), enabled);
                return;
            }
            _isRunning = !enabled;
            _cmbUsb.Enabled = enabled;
            _btnRefresh.Enabled = enabled;
            _chkFormat.Enabled = enabled;
            _chkDownloadRecovery.Enabled = enabled;
            _chkGenSmbios.Enabled = enabled;
            _chkCopyPostInstall.Enabled = enabled;
            _btnStart.Enabled = enabled && _usbDisks.Count > 0;
            _btnCancel.Enabled = !enabled;
        }

        private void RefreshUsbList()
        {
            _usbDisks.Clear();
            _cmbUsb.Items.Clear();

            try
            {
                using (var searcher = new ManagementObjectSearcher(
                    "SELECT PNPDeviceID, Index, Model, Size, InterfaceType, MediaType FROM Win32_DiskDrive"))
                {
                    foreach (ManagementObject drive in searcher.Get())
                    {
                        string iface = Convert.ToString(drive["InterfaceType"]) ?? "";
                        if (!iface.Equals("USB", StringComparison.OrdinalIgnoreCase)) continue;
                        string deviceId = Convert.ToString(drive["PNPDeviceID"]);
                        if (string.IsNullOrWhiteSpace(deviceId)) continue;
                        int index = Convert.ToInt32(drive["Index"]);
                        long size = drive["Size"] != null ? Convert.ToInt64(drive["Size"]) : 0;
                        if (size < 1800L * 1024 * 1024) continue; // Ignorar lectores vacíos o < 1.8 GB

                        string model = (Convert.ToString(drive["Model"]) ?? "Dispositivo USB").Trim();
                        string letter = FindDriveLetterForDisk(index);

                        var info = new UsbDiskInfo
                        {
                            Index = index,
                            DeviceId = deviceId,
                            Model = model,
                            SizeBytes = size,
                            InterfaceType = iface,
                            DriveLetter = letter
                        };
                        _usbDisks.Add(info);
                        _cmbUsb.Items.Add(info);
                    }
                }
            }
            catch (Exception ex)
            {
                Log("[ERROR] No se pudieron listar los discos USB: " + ex.Message);
            }

            if (_usbDisks.Count > 0)
            {
                _cmbUsb.SelectedIndex = _usbDisks.Count == 1 ? 0 : -1;
                _btnStart.Enabled = true;
                Log($"Detectadas {_usbDisks.Count} memoria(s) USB disponible(s).");
            }
            else
            {
                _cmbUsb.Items.Add("No se detectó ninguna memoria USB — conecta una y pulsa Refrescar");
                _cmbUsb.SelectedIndex = 0;
                _btnStart.Enabled = false;
                Log("No se detectó ninguna memoria USB conectada.");
            }
        }

        private const string Storage = @"root\Microsoft\Windows\Storage";
        private const string Installer = "ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg";

        private static void VerifyTarget(UsbDiskInfo disk)
        {
            using (var q = new ManagementObjectSearcher(
                $"SELECT * FROM Win32_DiskDrive WHERE Index={disk.Index}"))
            using (var storage = new ManagementObjectSearcher(Storage,
                $"SELECT * FROM MSFT_Disk WHERE Number={disk.Index}"))
            {
                var drive = q.Get().Cast<ManagementObject>().Single();
                var current = storage.Get().Cast<ManagementObject>().Single();
                if (!String.Equals(Convert.ToString(drive["PNPDeviceID"]), disk.DeviceId, StringComparison.OrdinalIgnoreCase)
                    || Convert.ToInt64(drive["Size"]) != disk.SizeBytes
                    || Convert.ToInt32(current["BusType"]) != 7
                    || !object.Equals(current["IsBoot"], false) || !object.Equals(current["IsSystem"], false)
                    || !object.Equals(current["IsReadOnly"], false) || !object.Equals(current["IsOffline"], false))
                    throw new InvalidOperationException("Disco cambiado, protegido o de sistema. Actualiza la lista de USB.");
            }
        }

        private static string FindDriveLetterForDisk(int diskIndex)
        {
            var candidates = new List<DriveInfo>();
            using (var q = new ManagementObjectSearcher(Storage,
                $"SELECT DriveLetter FROM MSFT_Partition WHERE DiskNumber={diskIndex}"))
            {
                foreach (ManagementObject part in q.Get())
                {
                    string letter = Convert.ToString(part["DriveLetter"]);
                    if (!Regex.IsMatch(letter ?? "", "^[A-Za-z]$")) continue;
                    var drive = new DriveInfo(letter);
                    if (drive.IsReady && drive.DriveFormat.Equals("FAT32", StringComparison.OrdinalIgnoreCase))
                        candidates.Add(drive);
                }
            }
            var labelled = candidates.Where(d => d.VolumeLabel.Equals("MACINSTALL", StringComparison.OrdinalIgnoreCase)).ToList();
            if (labelled.Count == 1) return labelled[0].Name;
            return candidates.Count == 1 ? candidates[0].Name : "";
        }

        private async Task StartWorkflowAsync()
        {
            if (_cmbUsb.SelectedIndex < 0 || _cmbUsb.SelectedIndex >= _usbDisks.Count)
            {
                MessageBox.Show("Selecciona una memoria USB válida.", "Sin USB", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            var disk = _usbDisks[_cmbUsb.SelectedIndex];
            bool doFormat = _chkFormat.Checked;
            bool doRecovery = _chkDownloadRecovery.Checked;
            bool doSmbios = _chkGenSmbios.Checked;
            bool doPostInstall = _chkCopyPostInstall.Checked;

            if (!doSmbios)
            {
                MessageBox.Show("La instalación automática requiere una identidad SMBIOS propia. Activa Generar SMBIOS para continuar.");
                return;
            }

            // Verificar que el payload embebido exista dentro del .exe
            if (Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip") == null)
            {
                MessageBox.Show(
                    "Este ejecutable no contiene el payload.zip embebido. Descarga la versión oficial desde GitHub Releases.",
                    "Payload faltante",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return;
            }

            string warnText = doFormat
                ? $"¡ATENCIÓN! Se borrarán TODOS los datos de:\n\n  {disk}\n\n" +
                  "Se creará una partición GPT FAT32 (MACINSTALL), se instalará OpenCore 1.0.8 (config-install.plist), " +
                  (doRecovery ? "se descargará macOS Sequoia 15.8.x (~750 MB) " : "") +
                  "y se copiará todo lo necesario para post-instalación.\n\n¿Deseas continuar?"
                : $"Se actualizarán los archivos en:\n\n  {disk}\n\nsin formatear la partición actual.\n\n¿Deseas continuar?";

            if (MessageBox.Show(warnText, "Confirmar preparación del USB", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes)
                return;

            SetControlsEnabled(false);
            _cts = new CancellationTokenSource();
            var ct = _cts.Token;
            string tempDir = Path.Combine(Path.GetTempPath(), "t14-usb-creator-" + Guid.NewGuid().ToString("N").Substring(0, 8));

            try
            {
                Directory.CreateDirectory(tempDir);
                VerifyTarget(disk);
                string usbRoot = disk.DriveLetter;

                // PASO 1: Formateo GPT + FAT32
                if (doFormat)
                {
                    SetProgress(5, "Paso 1/4: Formateando USB en GPT + FAT32...");
                    Log($"Formateando {disk} en GPT + FAT32 (etiqueta MACINSTALL)...");
                    usbRoot = await Task.Run(() => FormatUsbDisk(disk, ct), ct);
                    Log($"[OK] USB formateado y montado en {usbRoot}");
                }
                else
                {
                    if (string.IsNullOrEmpty(usbRoot) || !Directory.Exists(usbRoot))
                        throw new InvalidOperationException("Selecciona una USB FAT32 con letra asignada. Si tiene varias particiones FAT32, etiqueta una MACINSTALL.");
                    Log($"Usando partición existente en {usbRoot}");
                }

                VerifyTarget(disk);
                if (!String.Equals(usbRoot, FindDriveLetterForDisk(disk.Index), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("La partición cambió. Vuelve a seleccionar la USB.");
                if (new DriveInfo(usbRoot).AvailableFreeSpace < (doRecovery ? 1500L : 300L) * 1024 * 1024)
                    throw new IOException("Espacio insuficiente en la partición FAT32.");
                string stage = Path.Combine(usbRoot, "T14-stage-" + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(stage);
                Log($"Preparando y validando en {stage}. Si se interrumpe, se conserva la carpeta de trabajo.");
                // PASO 2: Extraer EFI y Post-Instalación desde el .exe embebido
                SetProgress(15, "Paso 2/4: Extrayendo EFI (OpenCore 1.0.8 + XeGfx Metal 3 + Audio HDMI v1.1.0 + S3) y archivos post-instalación...");
                await Task.Run(() => ExtractEmbeddedPayload(stage, tempDir, doPostInstall, ct), ct);
                SetProgress(35, "EFI y archivos de post-instalación copiados correctamente.");

                // PASO 3: Generar e inyectar SMBIOS único MacBookPro16,2
                string generatedSerial = "";
                if (doSmbios)
                {
                    SetProgress(40, "Paso 3/4: Generando SMBIOS único MacBookPro16,2 con macserial.exe...");
                    generatedSerial = await Task.Run(() => GenerateAndInjectSmbios(stage, tempDir), ct);
                    Log($"[OK] SMBIOS único generado e inyectado en todos los perfiles");
                }

                // PASO 4: Descargar Recovery oficial de macOS Sequoia 15.8.x desde Apple
                if (doRecovery)
                {
                    SetProgress(45, "Paso 4/4: Conectando con Apple para descargar macOS Sequoia 15.8.x...");
                    await DownloadSequoiaRecoveryAsync(stage, ct);
                }

                ct.ThrowIfCancellationRequested();
                VerifyTarget(disk);
                if (!String.Equals(usbRoot, FindDriveLetterForDisk(disk.Index), StringComparison.OrdinalIgnoreCase))
                    throw new IOException("La unidad de destino cambió.");
                CommitStage(usbRoot, stage);
                SetProgress(100, "Archivos seleccionados instalados.");
                Log("=================================================================");
                Log("¡PROCESO COMPLETADO CON ÉXITO!");
                Log($"Unidad lista: {usbRoot}");
                if (!string.IsNullOrEmpty(generatedSerial))
                    Log($"SMBIOS generado: MacBookPro16,2");
                Log("=================================================================");

                string doneMsg =
                    $"Archivos copiados a {usbRoot}.\n\n" +
                    (string.IsNullOrEmpty(generatedSerial) ? "" : $"SMBIOS generado: MacBookPro16,2\n\n") +
                    "Siguientes pasos en tu ThinkPad T14 Gen 2:\n" +
                    "1. Enciende presionando F12 y selecciona el USB 'MACINSTALL'.\n" +
                    "2. En OpenCore elige 'macOS Base System' e instala macOS Sequoia.\n" +
                    "3. Al entrar al escritorio de macOS por primera vez, abre el DMG Metal 3 y ejecuta la app que contiene.";

                if (!doRecovery || !doPostInstall) doneMsg = "Se copiaron los componentes seleccionados. Comprueba Recovery y el instalador antes de arrancar.";
                MessageBox.Show(doneMsg, "¡USB Listo!", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            catch (OperationCanceledException)
            {
                SetProgress(0, "Operación cancelada por el usuario.");
                Log("[CANCELADO] Proceso detenido por el usuario.");
            }
            catch (Exception ex)
            {
                SetProgress(0, "Error durante la preparación del USB.");
                Log("[ERROR] " + ex.Message);
                MessageBox.Show("Ocurrió un error:\n\n" + ex.Message, "Error", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally
            {
                try { if (Directory.Exists(tempDir)) Directory.Delete(tempDir, true); } catch { }
                SetControlsEnabled(true);
                RefreshUsbList();
            }
        }

        private string FormatUsbDisk(UsbDiskInfo disk, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();

            VerifyTarget(disk);
            // Windows diskpart limita FAT32 nativo a 32 GB. Si el USB es > 28 GB creamos una partición de 16 GB FAT32.
            bool limitPartition = disk.SizeBytes > 28L * 1024 * 1024 * 1024;
            string createPartCmd = limitPartition ? "create partition primary size=16384" : "create partition primary";
            if (limitPartition)
                Log($"USB mayor a 28 GB ({disk.SizeGb:F1} GB): creando partición GPT FAT32 de 16 GB para máxima compatibilidad UEFI.");

            string dpScriptPath = Path.Combine(Path.GetTempPath(), "t14_diskpart_" + Guid.NewGuid().ToString("N") + ".txt");
            string dpScript =
                $"select disk {disk.Index}\r\n" +
                "clean\r\n" +
                "convert gpt\r\n" +
                $"{createPartCmd}\r\n" +
                "format fs=fat32 quick label=\"MACINSTALL\"\r\n" +
                "assign\r\n" +
                "exit\r\n";

            File.WriteAllText(dpScriptPath, dpScript, Encoding.ASCII);
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = "diskpart.exe",
                    Arguments = $"/s \"{dpScriptPath}\"",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    CreateNoWindow = true
                };
                using (var proc = Process.Start(psi))
                {
                    string stdout = proc.StandardOutput.ReadToEnd();
                    string stderr = proc.StandardError.ReadToEnd();
                    proc.WaitForExit();
                    if (proc.ExitCode != 0)
                        throw new Exception($"diskpart falló (código {proc.ExitCode}):\n{stdout}\n{stderr}");
                }
            }
            finally
            {
                try { File.Delete(dpScriptPath); } catch { }
            }

            // Esperar hasta 12 segundos a que Windows monte la nueva letra de unidad
            for (int i = 0; i < 24; i++)
            {
                ct.ThrowIfCancellationRequested();
                Thread.Sleep(500);
                string letter = FindDriveLetterForDisk(disk.Index);
                if (!string.IsNullOrEmpty(letter) && Directory.Exists(letter))
                    return letter;
            }
            throw new Exception("El USB se formateó pero Windows no asignó una letra de unidad automáticamente. Desconecta y reconecta el USB.");
        }

        private static void CommitStage(string root, string stage)
        {
            string backup = Path.Combine(root, "T14-backup-" + Guid.NewGuid().ToString("N"));
            var undo = new Stack<Action>();
            Directory.CreateDirectory(backup);
            try
            {
                // Change only our boot folders. Keep Microsoft and other EFI vendors in place.
                foreach (string item in new[] { Installer, "com.apple.recovery.boot", "EFI/OC", "EFI/BOOT" })
                {
                    string incoming = Path.Combine(stage, item);
                    if (!File.Exists(incoming) && !Directory.Exists(incoming)) continue;
                    string target = Path.Combine(root, item);
                    string saved = Path.Combine(backup, item);
                    Directory.CreateDirectory(Path.GetDirectoryName(target));
                    Directory.CreateDirectory(Path.GetDirectoryName(saved));
                    Action<string,string> move = (a,b) => {
                        if (Directory.Exists(a)) Directory.Move(a,b);
                        else File.Move(a,b);
                    };
                    if (Directory.Exists(target) || File.Exists(target))
                    {
                        move(target, saved);
                        undo.Push(() => move(saved, target));
                    }
                    move(incoming, target);
                    undo.Push(() => move(target, incoming));
                }
            }
            catch
            {
                while (undo.Count > 0) undo.Pop()();
                throw;
            }
            try { Directory.Delete(Path.Combine(stage, "EFI")); Directory.Delete(stage); }
            catch (IOException) { /* Preserve unexpected files. */ }
        }

        private void ExtractEmbeddedPayload(string usbRoot, string tempDir, bool includePostInstall, CancellationToken ct)
        {
            string appDest = Path.Combine(usbRoot, Installer);

            using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
            using (var zip = new ZipArchive(stream, ZipArchiveMode.Read))
            {
                int total = zip.Entries.Count;
                int count = 0;

                foreach (var entry in zip.Entries)
                {
                    ct.ThrowIfCancellationRequested();
                    count++;
                    if (string.IsNullOrEmpty(entry.Name)) continue;

                    string norm = entry.FullName.Replace('\\', '/').TrimStart('/');

                    // Extraer macserial.exe y ocvalidate.exe a tempDir para paso SMBIOS
                    if (norm.Equals("tools/macserial.exe", StringComparison.OrdinalIgnoreCase) ||
                        norm.Equals("tools/ocvalidate.exe", StringComparison.OrdinalIgnoreCase))
                    {
                        string tmpFile = Path.Combine(tempDir, Path.GetFileName(norm));
                        entry.ExtractToFile(tmpFile, true);
                        continue;
                    }

                    // 1) Copiar EFI/ a la raíz del USB
                    if (norm.StartsWith("EFI/", StringComparison.OrdinalIgnoreCase))
                    {
                        string destFile = Path.Combine(usbRoot, norm.Replace('/', Path.DirectorySeparatorChar));
                        Directory.CreateDirectory(Path.GetDirectoryName(destFile));
                        entry.ExtractToFile(destFile, true);
                    }
                    // Preserve the signed app, file modes and links inside the original DMG.
                    else if (includePostInstall && norm.Equals(Installer, StringComparison.OrdinalIgnoreCase))
                    {
                        entry.ExtractToFile(appDest, false);
                        using (var sha = SHA256.Create())
                        using (var original = entry.Open())
                        using (var copy = File.OpenRead(appDest))
                            if (!sha.ComputeHash(original).SequenceEqual(sha.ComputeHash(copy)))
                                throw new IOException("Falló la verificación del DMG.");
                    }

                    if (count % 40 == 0 || count == total)
                    {
                        int pct = 15 + (int)(20.0 * count / Math.Max(1, total));
                        SetProgress(pct, $"Paso 2/4: Extrayendo archivos ({count}/{total})...");
                    }
                }
            }

            // En la raíz del USB (para primera instalación), activar config-install.plist como config.plist
            // y guardar el acelerado como config-acelerado.plist
            string usbOc = Path.Combine(usbRoot, "EFI", "OC");
            string mainCfg = Path.Combine(usbOc, "config.plist");
            string installCfg = Path.Combine(usbOc, "config-install.plist");
            string accelCfg = Path.Combine(usbOc, "config-acelerado.plist");

            if (!File.Exists(installCfg))
                throw new Exception("No se encontró EFI\\OC\\config-install.plist dentro del paquete.");

            File.Copy(mainCfg, accelCfg, true);
            File.Copy(installCfg, mainCfg, true);
            Log("[OK] Activado config-install.plist (VESA + verbose) en el USB para la primera instalación.");
            Log("[OK] Guardado config-acelerado.plist (XeGfx Metal 3 + Cursor HW HDMI + Audio HDMI v1.1.0) listo para Fase 2.");
            if (includePostInstall)
            {
                if (!File.Exists(appDest)) throw new IOException("Falta el instalador DMG.");
                Log($"[OK] DMG verificado en {appDest}");
            }
        }

        private string GenerateAndInjectSmbios(string usbRoot, string tempDir)
        {
            string macserial = Path.Combine(tempDir, "macserial.exe");
            string ocvalidate = Path.Combine(tempDir, "ocvalidate.exe");
            if (!File.Exists(macserial))
                throw new Exception("No se encontró macserial.exe en el paquete embebido.");

            var psi = new ProcessStartInfo
            {
                FileName = macserial,
                Arguments = "-m MacBookPro16,2 -n 1",
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true
            };

            string output;
            using (var proc = Process.Start(psi))
            {
                output = proc.StandardOutput.ReadToEnd();
                proc.WaitForExit();
            }

            string line = output
                .Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
                .FirstOrDefault(l => l.Contains("|"));
            if (string.IsNullOrEmpty(line))
                throw new Exception("No se pudo leer la salida de macserial.exe: " + output);

            string[] parts = line.Split('|');
            string serial = parts[0].Trim();
            string mlb = parts[1].Trim();
            string uuid = Guid.NewGuid().ToString().ToUpperInvariant();

            byte[] romBytes = new byte[6];
            using (var rng = RandomNumberGenerator.Create())
            {
                byte[] rand3 = new byte[3];
                rng.GetBytes(rand3);
                romBytes[0] = 0x3C;
                romBytes[1] = 0x22;
                romBytes[2] = 0xFB;
                romBytes[3] = rand3[0];
                romBytes[4] = rand3[1];
                romBytes[5] = rand3[2];
            }
            string romBase64 = Convert.ToBase64String(romBytes);
            Log("Identidad SMBIOS generada.");

            var targetDirs = new List<string> { Path.Combine(usbRoot, "EFI", "OC") };
            var utf8NoBom = new UTF8Encoding(false);
            foreach (string dir in targetDirs)
            {
                if (!Directory.Exists(dir)) continue;
                foreach (string plistPath in Directory.GetFiles(dir, "config*.plist"))
                {
                    string content = File.ReadAllText(plistPath, Encoding.UTF8);
                    int idx = content.IndexOf("<key>PlatformInfo</key>", StringComparison.Ordinal);
                    if (idx < 0) throw new InvalidDataException("Falta PlatformInfo en " + plistPath);

                    string prefix = content.Substring(0, idx);
                    string tail = content.Substring(idx);
                    tail = ReplaceFirstPlistValue(tail, "MLB", "string", mlb);
                    tail = ReplaceFirstPlistValue(tail, "ROM", "data", romBase64);
                    tail = ReplaceFirstPlistValue(tail, "SystemSerialNumber", "string", serial);
                    tail = ReplaceFirstPlistValue(tail, "SystemUUID", "string", uuid);

                    if (new[] { serial, mlb, uuid, romBase64 }.Any(v => !tail.Contains(v)))
                        throw new InvalidDataException("SMBIOS incompleto en " + plistPath);
                    File.WriteAllText(plistPath, prefix + tail, utf8NoBom);
                }
            }

            if (!File.Exists(ocvalidate)) throw new FileNotFoundException("Falta ocvalidate.exe");
            foreach (var profile in Directory.GetFiles(targetDirs[0], "config*.plist"))
            {
                string cfgToCheck = profile;
                var valPsi = new ProcessStartInfo
                {
                    FileName = ocvalidate,
                    Arguments = $"\"{cfgToCheck}\"",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    CreateNoWindow = true
                };
                using (var proc = Process.Start(valPsi))
                {
                    string valOut = proc.StandardOutput.ReadToEnd() + proc.StandardError.ReadToEnd();
                    proc.WaitForExit();
                    if (proc.ExitCode == 0)
                        Log("[OK] ocvalidate.exe: config.plist del USB validado sin errores.");
                    else
                        throw new InvalidDataException("ocvalidate rechazó config.plist. " + valOut.Trim());
                }
            }

            return serial;
        }

        private static string ReplaceFirstPlistValue(string text, string key, string tag, string newVal)
        {
            string pat = $"(<key>{Regex.Escape(key)}</key>\\s*)(?:<{tag}>.*?</{tag}>|<{tag}\\s*/>)";
            var rx = new Regex(pat, RegexOptions.Singleline);
            return rx.Replace(text, $"$1<{tag}>{newVal}</{tag}>", 1);
        }

        private static string RandomHexUpper(int chars)
        {
            byte[] bytes = new byte[(chars + 1) / 2];
            using (var rng = RandomNumberGenerator.Create())
                rng.GetBytes(bytes);
            var sb = new StringBuilder(chars);
            foreach (byte b in bytes)
                sb.Append(b.ToString("X2"));
            return sb.ToString().Substring(0, chars);
        }

        private async Task DownloadSequoiaRecoveryAsync(string usbRoot, CancellationToken ct)
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;

            Log("Solicitando sesión a osrecovery.apple.com...");
            string sessionCookie = await Task.Run(() =>
            {
                var req = (HttpWebRequest)WebRequest.Create("http://osrecovery.apple.com/");
                req.Method = "GET";
                req.UserAgent = "InternetRecovery/1.0";
                req.KeepAlive = false;
                req.Timeout = 30000;
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    string[] cookieHeaders = resp.Headers.GetValues("Set-Cookie") ?? new string[0];
                    string setCookie = string.Join("; ", cookieHeaders);
                    foreach (string part in setCookie.Split(new[] { "; ", ";", "," }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        string trimmed = part.Trim();
                        if (trimmed.StartsWith("session=", StringComparison.OrdinalIgnoreCase))
                            return trimmed;
                    }
                    throw new Exception("Apple no devolvió una cookie de sesión válida.");
                }
            }, ct);

            Log($"Consultando imagen oficial de macOS Sequoia 15.8.x (Board-ID: {SequoiaBoardId})...");
            var info = await Task.Run(() =>
            {
                string body =
                    $"cid={RandomHexUpper(16)}\n" +
                    $"sn={GenericMlb}\n" +
                    $"bid={SequoiaBoardId}\n" +
                    $"k={RandomHexUpper(64)}\n" +
                    $"fg={RandomHexUpper(64)}\n" +
                    "os=latest";
                byte[] bodyBytes = Encoding.ASCII.GetBytes(body);

                var req = (HttpWebRequest)WebRequest.Create("http://osrecovery.apple.com/InstallationPayload/RecoveryImage");
                req.Method = "POST";
                req.UserAgent = "InternetRecovery/1.0";
                req.ContentType = "text/plain";
                req.KeepAlive = false;
                req.Timeout = 30000;
                req.Headers.Add("Cookie", sessionCookie);
                req.ContentLength = bodyBytes.Length;

                using (var reqStream = req.GetRequestStream())
                    reqStream.Write(bodyBytes, 0, bodyBytes.Length);

                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var reader = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    string text = reader.ReadToEnd();
                    var dict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    foreach (string line in text.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        int sep = line.IndexOf(": ", StringComparison.Ordinal);
                        if (sep > 0)
                            dict[line.Substring(0, sep).Trim()] = line.Substring(sep + 2).Trim();
                    }
                    foreach (string reqKey in new[] { "AP", "AU", "AT", "CU", "CT" })
                    {
                        if (!dict.ContainsKey(reqKey))
                            throw new Exception($"Respuesta incompleta de Apple (falta clave {reqKey}).");
                    }
                    return dict;
                }
            }, ct);

            Log($"Producto recibido de Apple: {info["AP"]}");
            string recDir = Path.Combine(usbRoot, "com.apple.recovery.boot");
            Directory.CreateDirectory(recDir);

            // 1. Descargar BaseSystem.chunklist
            string cnkPath = Path.Combine(recDir, "BaseSystem.chunklist");
            Log("Descargando BaseSystem.chunklist...");
            await DownloadAssetAsync(info["CU"], info["CT"], cnkPath, 46, 48, "BaseSystem.chunklist", ct);

            // 2. Descargar BaseSystem.dmg
            string dmgPath = Path.Combine(recDir, "BaseSystem.dmg");
            Log("Descargando BaseSystem.dmg (macOS Sequoia Recovery, ~750 MB)...");
            await DownloadAssetAsync(info["AU"], info["AT"], dmgPath, 48, 98, "BaseSystem.dmg", ct);
            Log("[OK] Imagen de recuperación de macOS Sequoia descargada en com.apple.recovery.boot\\.");
        }

        private async Task DownloadAssetAsync(
            string url,
            string assetToken,
            string destPath,
            int pctStart,
            int pctEnd,
            string label,
            CancellationToken ct)
        {
            await Task.Run(() =>
            {
                var req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = "GET";
                req.UserAgent = "InternetRecovery/1.0";
                req.KeepAlive = false;
                req.Timeout = 60000;
                req.ReadWriteTimeout = 60000;
                req.Headers.Add("Cookie", "AssetToken=" + assetToken);

                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var netStream = resp.GetResponseStream())
                using (var fileStream = new FileStream(destPath, FileMode.Create, FileAccess.Write, FileShare.None, 131072))
                {
                    long totalBytes = resp.ContentLength;
                    long readTotal = 0;
                    byte[] buffer = new byte[131072];
                    var sw = Stopwatch.StartNew();
                    long lastUiMs = 0;

                    int read;
                    while ((read = netStream.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        ct.ThrowIfCancellationRequested();
                        fileStream.Write(buffer, 0, read);
                        readTotal += read;

                        if (sw.ElapsedMilliseconds - lastUiMs >= 250)
                        {
                            lastUiMs = sw.ElapsedMilliseconds;
                            double mbDone = readTotal / (1024.0 * 1024.0);
                            double speed = mbDone / Math.Max(0.1, sw.Elapsed.TotalSeconds);
                            if (totalBytes > 0)
                            {
                                double mbTotal = totalBytes / (1024.0 * 1024.0);
                                double frac = (double)readTotal / totalBytes;
                                int pct = pctStart + (int)((pctEnd - pctStart) * frac);
                                SetProgress(pct, $"Descargando {label}: {mbDone:F1} / {mbTotal:F1} MB ({frac * 100:F0}%) — {speed:F1} MB/s");
                            }
                            else
                            {
                                SetProgress(pctStart, $"Descargando {label}: {mbDone:F1} MB — {speed:F1} MB/s");
                            }
                        }
                    }

                    fileStream.Flush();
                    if (totalBytes > 0 && readTotal != totalBytes)
                        throw new Exception($"Descarga incompleta de {label} ({readTotal} de {totalBytes} bytes).");
                }
            }, ct);
        }

        [STAThread]
        public static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }
}
