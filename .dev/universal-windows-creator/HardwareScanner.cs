using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Management;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace UniversalHackintoshCreator
{
    public sealed class MachineProfile
    {
        public string SchemaVersion { get; set; } = "2.0";
        public string ScannedAt { get; set; } = DateTime.UtcNow.ToString("o");
        public string Manufacturer { get; set; } = "Unknown";
        public string Model { get; set; } = "Unknown";
        public string OemPack { get; set; } = "generic";
        public bool IsLaptop { get; set; } = true;
        public bool IsThinkPadT14Gen2 { get; set; } = false;

        // CPU
        public string CpuName { get; set; } = "Unknown CPU";
        public string CpuVendor { get; set; } = "GenuineIntel";
        public int CpuFamily { get; set; } = 6;
        public int CpuModel { get; set; } = 0;
        public int CpuStepping { get; set; } = 0;
        public int CpuCores { get; set; } = 4;
        public int CpuThreads { get; set; } = 8;
        public string CpuGeneration { get; set; } = "unknown";
        public string CpuGenerationLabel { get; set; } = "Desconocido";

        // GPUs
        public bool HasIntelIgpu { get; set; } = false;
        public string IntelIgpuDevId { get; set; } = "";
        public string IntelIgpuName { get; set; } = "";
        public bool HasSupportedAmdDgpu { get; set; } = false;
        public string AmdDgpuDevId { get; set; } = "";
        public string AmdDgpuName { get; set; } = "";
        public bool AmdDgpuNeedsPikera { get; set; } = false;
        public bool HasUnsupportedDgpu { get; set; } = false;
        public string UnsupportedDgpuName { get; set; } = "";
        public string GraphicsDriver { get; set; } = "WhateverGreen";
        public bool RequiresGraphicsRootPatch { get; set; } = false;

        // Audio
        public string AudioCodecId { get; set; } = "";
        public string AudioCodecName { get; set; } = "Genérico HDA";
        public int AudioLayoutId { get; set; } = 11;
        public List<int> AudioLayoutCandidates { get; set; } = new List<int> { 11, 1, 3, 13, 21, 28, 97 };
        public bool HasIntelSstDmic { get; set; } = false;

        // Network
        public string WifiType { get; set; } = "none";
        public string WifiName { get; set; } = "No detectado";
        public string EthernetDriver { get; set; } = "none";
        public string EthernetName { get; set; } = "No detectado";
        public bool HasIntelBluetooth { get; set; } = false;
        public bool HasBroadcomBluetooth { get; set; } = false;

        // Input / Touchpad
        public string TouchpadBus { get; set; } = "ps2"; // i2c_hid, smbus_synaptics, ps2, none
        public string TouchpadDetails { get; set; } = "PS2 estándar";

        // Thunderbolt 4 / USB4
        public bool HasThunderbolt4Nhi { get; set; } = false;
        public List<string> ThunderboltNhiIds { get; set; } = new List<string>();

        // Storage & Card Reader
        public bool HasNvme { get; set; } = false;
        public bool HasSkHynixPc711 { get; set; } = false;
        public string CardReaderType { get; set; } = "none"; // realtek, genesys, none

        // Power / S3
        public bool SupportsS3Sleep { get; set; } = true;
        public bool OnlyModernStandbyS0ix { get; set; } = false;
        public bool IsHpLaptop { get; set; } = false;

        // Computed OpenCore Target
        public string RecommendedSmbios { get; set; } = "MacBookPro16,2";
        public string CompatibilityLevel { get; set; } = "COMPATIBLE"; // COMPATIBLE, WARNING, UNSUPPORTED
        public List<string> Warnings { get; set; } = new List<string>();
        public List<string> Notes { get; set; } = new List<string>();

        public string ToJson()
        {
            var js = new JavaScriptSerializer { MaxJsonLength = 1024 * 1024 };
            return js.Serialize(this);
        }
    }

    internal static class HardwareScanner
    {
        private static readonly HashSet<string> SupportedAmdPolarisVega = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            { "67DF", "67EF", "67FF", "699F", "687F", "6863", "66AF" };
        private static readonly HashSet<string> SupportedAmdNavi = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            { "731F", "7340", "7312", "73BF", "73AF", "73FF", "73EF", "73DF" };
        private static readonly HashSet<string> ThunderboltNhiIds = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            { "9A1B", "9A1D", "9A1F", "9A21", "463E", "466D", "A73E", "A76D", "7EB2", "7EC2", "7EC3", "A833", "A834", "E333", "E334", "E433", "E434" };

        private sealed class CodecEntry
        {
            public string Name;
            public int DefaultLayout;
            public int[] Layouts;
            public Dictionary<string, int[]> BrandLayouts;
        }

        private static readonly Dictionary<string, CodecEntry> AudioCodecDb = new Dictionary<string, CodecEntry>(StringComparer.OrdinalIgnoreCase)
        {
            ["10EC0257"] = new CodecEntry { Name = "Realtek ALC257", DefaultLayout = 97, Layouts = new[] { 97, 11, 18, 86, 96, 99, 100, 101 }, BrandLayouts = new Dictionary<string, int[]> { ["lenovo"] = new[] { 97, 11, 18, 86, 99 } } },
            ["10EC0256"] = new CodecEntry { Name = "Realtek ALC256 (ALC3246)", DefaultLayout = 11, Layouts = new[] { 11, 13, 21, 28, 56, 66, 69, 76, 97 }, BrandLayouts = new Dictionary<string, int[]> { ["dell"] = new[] { 11, 13, 21, 56, 66, 69 } } },
            ["10EC0255"] = new CodecEntry { Name = "Realtek ALC255 (ALC3234)", DefaultLayout = 11, Layouts = new[] { 11, 3, 13, 17, 18, 27, 28, 30, 71, 99 } },
            ["10EC0285"] = new CodecEntry { Name = "Realtek ALC285", DefaultLayout = 11, Layouts = new[] { 11, 21, 31, 51, 61, 71, 81, 88 } },
            ["10EC0287"] = new CodecEntry { Name = "Realtek ALC287", DefaultLayout = 21, Layouts = new[] { 21, 11, 31, 69 } },
            ["10EC0289"] = new CodecEntry { Name = "Realtek ALC289", DefaultLayout = 11, Layouts = new[] { 11, 15, 21, 28, 87, 99 } },
            ["10EC0294"] = new CodecEntry { Name = "Realtek ALC294", DefaultLayout = 11, Layouts = new[] { 11, 12, 13, 21, 22, 28, 44, 66 } },
            ["10EC0295"] = new CodecEntry { Name = "Realtek ALC295 (ALC3254)", DefaultLayout = 13, Layouts = new[] { 13, 1, 3, 14, 15, 21, 22, 28, 77 } },
            ["10EC0298"] = new CodecEntry { Name = "Realtek ALC298", DefaultLayout = 11, Layouts = new[] { 11, 3, 13, 28, 29, 30, 47, 72, 99 } },
            ["10EC0269"] = new CodecEntry { Name = "Realtek ALC269", DefaultLayout = 11, Layouts = new[] { 11, 1, 3, 13, 27, 28, 29, 32, 88 } },
            ["10EC0233"] = new CodecEntry { Name = "Realtek ALC233", DefaultLayout = 11, Layouts = new[] { 11, 3, 4, 5, 13, 27, 28, 33 } },
            ["10EC0236"] = new CodecEntry { Name = "Realtek ALC236", DefaultLayout = 11, Layouts = new[] { 11, 3, 12, 14, 15, 16, 17, 36, 54 } },
            ["10EC0245"] = new CodecEntry { Name = "Realtek ALC245", DefaultLayout = 11, Layouts = new[] { 11, 12, 13 } },
            ["10EC0887"] = new CodecEntry { Name = "Realtek ALC887", DefaultLayout = 1, Layouts = new[] { 1, 2, 3, 5, 7, 11, 13, 17, 18, 20, 40, 50, 52, 99 } },
            ["10EC0892"] = new CodecEntry { Name = "Realtek ALC892", DefaultLayout = 1, Layouts = new[] { 1, 2, 3, 5, 7, 11, 12, 15, 18, 22, 28, 31, 90, 99 } },
            ["10EC0897"] = new CodecEntry { Name = "Realtek ALC897", DefaultLayout = 11, Layouts = new[] { 11, 12, 13, 21, 23, 66, 69 } },
            ["10EC1200"] = new CodecEntry { Name = "Realtek ALC1200", DefaultLayout = 1, Layouts = new[] { 1, 2, 3, 11, 49, 50, 51, 52 } },
            ["10EC1220"] = new CodecEntry { Name = "Realtek ALC1220", DefaultLayout = 1, Layouts = new[] { 1, 2, 3, 5, 7, 11, 13, 15, 16, 21, 27, 28, 29, 34 } },
            ["14F1510F"] = new CodecEntry { Name = "Conexant CX20751/2", DefaultLayout = 3, Layouts = new[] { 3, 21, 28 } },
            ["14F15111"] = new CodecEntry { Name = "Conexant CX20753/4", DefaultLayout = 3, Layouts = new[] { 3, 14, 15, 21, 28 } },
            ["14F11F86"] = new CodecEntry { Name = "Conexant CX8070", DefaultLayout = 15, Layouts = new[] { 15, 20 } }
        };

        public static MachineProfile ScanThisMachine(Action<string> log = null)
        {
            var p = new MachineProfile();
            void Log(string s) => log?.Invoke(s);

            ScanSystemAndChassis(p);
            ScanCpu(p);
            ScanPnpAndPci(p);
            ScanStorage(p);
            ScanSleepCapabilities(p);
            ClassifyCompatibility(p);

            Log($"Equipo detectado: {p.Manufacturer} {p.Model} ({(p.IsLaptop ? "Laptop" : "Desktop/Mini-PC")}) [Pack: {p.OemPack}]");
            Log($"CPU: {p.CpuName} -> {p.CpuGenerationLabel} (Model 0x{p.CpuModel:X2}, Stepping {p.CpuStepping})");
            Log($"Gráficos: {p.GraphicsDriver} | Intel iGPU: {(p.HasIntelIgpu ? p.IntelIgpuDevId : "No")} | AMD dGPU: {(p.HasSupportedAmdDgpu ? p.AmdDgpuDevId : "No")} | dGPU no soportada: {(p.HasUnsupportedDgpu ? p.UnsupportedDgpuName : "No")}");
            Log($"Audio: {p.AudioCodecName} ({p.AudioCodecId}) -> layout-id={p.AudioLayoutId} | DMIC SST: {p.HasIntelSstDmic}");
            Log($"Red: Wi-Fi={p.WifiType} ({p.WifiName}) | Ethernet={p.EthernetDriver} ({p.EthernetName})");
            Log($"Touchpad: {p.TouchpadBus} ({p.TouchpadDetails}) | Thunderbolt 4 NHI: {(p.HasThunderbolt4Nhi ? string.Join(",", p.ThunderboltNhiIds) : "No")}");
            Log($"Energía BIOS: S3={(p.SupportsS3Sleep ? "Sí" : "No")} | SMBIOS recomendado: {p.RecommendedSmbios}");
            return p;
        }

        private static void ScanSystemAndChassis(MachineProfile p)
        {
            try
            {
                using (var s = new ManagementObjectSearcher("SELECT Manufacturer, Model, SystemFamily FROM Win32_ComputerSystem"))
                {
                    foreach (ManagementObject obj in s.Get())
                    {
                        p.Manufacturer = (Convert.ToString(obj["Manufacturer"]) ?? "Unknown").Trim();
                        string model = (Convert.ToString(obj["Model"]) ?? "").Trim();
                        string fam = (Convert.ToString(obj["SystemFamily"]) ?? "").Trim();
                        p.Model = string.IsNullOrEmpty(fam) || model.IndexOf(fam, StringComparison.OrdinalIgnoreCase) >= 0
                            ? model
                            : $"{fam} ({model})";
                    }
                }
            }
            catch { }

            bool hasBattery = false;
            try
            {
                using (var s = new ManagementObjectSearcher("SELECT DeviceID FROM Win32_Battery"))
                {
                    foreach (ManagementObject _ in s.Get()) { hasBattery = true; break; }
                }
            }
            catch { }

            bool laptopChassis = hasBattery;
            try
            {
                using (var s = new ManagementObjectSearcher("SELECT ChassisTypes FROM Win32_SystemEnclosure"))
                {
                    foreach (ManagementObject obj in s.Get())
                    {
                        if (obj["ChassisTypes"] is ushort[] types)
                        {
                            // 8=Portable, 9=Laptop, 10=Notebook, 11=HandHeld, 14=SubNotebook, 30=Tablet, 31=Convertible, 32=Detachable
                            if (types.Any(t => t == 8 || t == 9 || t == 10 || t == 11 || t == 14 || t == 30 || t == 31 || t == 32))
                                laptopChassis = true;
                        }
                    }
                }
            }
            catch { }
            p.IsLaptop = laptopChassis;

            string mfgLow = p.Manufacturer.ToLowerInvariant();
            string modLow = p.Model.ToLowerInvariant();
            if (mfgLow.Contains("lenovo") && (modLow.Contains("thinkpad") || modLow.Contains("20w") || modLow.Contains("20u") || modLow.Contains("20s") || modLow.Contains("20x")))
            {
                p.OemPack = "lenovo_thinkpad";
                if (modLow.Contains("t14 gen 2") || modLow.Contains("20w0") || modLow.Contains("20w1"))
                    p.IsThinkPadT14Gen2 = true;
            }
            else if (mfgLow.Contains("dell")) p.OemPack = "dell";
            else if (mfgLow.Contains("hp") || mfgLow.Contains("hewlett"))
            {
                p.OemPack = "hp";
                p.IsHpLaptop = p.IsLaptop;
            }
            else if (mfgLow.Contains("asus")) p.OemPack = "asus";
            else if (mfgLow.Contains("acer")) p.OemPack = "acer";
            else p.OemPack = p.IsLaptop ? "generic_laptop" : "generic_desktop";
        }

        private static void ScanCpu(MachineProfile p)
        {
            try
            {
                using (var s = new ManagementObjectSearcher("SELECT Name, Manufacturer, Caption, NumberOfCores, NumberOfLogicalProcessors FROM Win32_Processor"))
                {
                    foreach (ManagementObject obj in s.Get())
                    {
                        p.CpuName = (Convert.ToString(obj["Name"]) ?? "Unknown CPU").Trim();
                        p.CpuVendor = (Convert.ToString(obj["Manufacturer"]) ?? "GenuineIntel").Trim();
                        p.CpuCores = obj["NumberOfCores"] != null ? Convert.ToInt32(obj["NumberOfCores"]) : 4;
                        p.CpuThreads = obj["NumberOfLogicalProcessors"] != null ? Convert.ToInt32(obj["NumberOfLogicalProcessors"]) : 8;
                        string caption = Convert.ToString(obj["Caption"]) ?? "";
                        var mFam = Regex.Match(caption, @"Family\s+(\d+)", RegexOptions.IgnoreCase);
                        var mMod = Regex.Match(caption, @"Model\s+(\d+)", RegexOptions.IgnoreCase);
                        var mStp = Regex.Match(caption, @"Stepping\s+(\d+)", RegexOptions.IgnoreCase);
                        if (mFam.Success) p.CpuFamily = int.Parse(mFam.Groups[1].Value);
                        if (mMod.Success) p.CpuModel = int.Parse(mMod.Groups[1].Value);
                        if (mStp.Success) p.CpuStepping = int.Parse(mStp.Groups[1].Value);
                        break;
                    }
                }
            }
            catch { }

            if (!p.CpuVendor.Equals("GenuineIntel", StringComparison.OrdinalIgnoreCase))
            {
                p.CpuGeneration = "unsupported_vendor";
                p.CpuGenerationLabel = $"CPU no Intel ({p.CpuVendor})";
                return;
            }

            string name = p.CpuName;
            // Deterministic Intel Family 6 Model + Name classification (Dortania + Intel SDM)
            switch (p.CpuModel)
            {
                case 78: // 0x4E Skylake-U/Y
                case 94: // 0x5E Skylake-H/S
                    p.CpuGeneration = "skylake";
                    p.CpuGenerationLabel = "Intel 6ª Gen (Skylake)";
                    break;
                case 142: // 0x8E Kaby Lake-U (step 9), KBL-R (step 10), Whiskey Lake (step 11/12), Comet Lake-U (step 12 + 10xxx)
                    if (Regex.IsMatch(name, @"\b(10\d{3}|i[3579]-10)"))
                    {
                        p.CpuGeneration = "cometlake";
                        p.CpuGenerationLabel = "Intel 10ª Gen (Comet Lake-U)";
                    }
                    else if (p.CpuStepping >= 11 || Regex.IsMatch(name, @"\b(8[256]65|8[123567]65)"))
                    {
                        p.CpuGeneration = "coffeelake";
                        p.CpuGenerationLabel = "Intel 8ª Gen (Whiskey Lake / Coffee Lake)";
                    }
                    else
                    {
                        p.CpuGeneration = "kabylake";
                        p.CpuGenerationLabel = "Intel 7ª/8ª Gen (Kaby Lake)";
                    }
                    break;
                case 158: // 0x9E Kaby Lake-H/S (step 9) vs Coffee Lake 8th/9th Gen (step >= 10)
                    if (p.CpuStepping >= 10 || Regex.IsMatch(name, @"\b([89]\d{3})"))
                    {
                        p.CpuGeneration = "coffeelake";
                        p.CpuGenerationLabel = "Intel 8ª/9ª Gen (Coffee Lake)";
                    }
                    else
                    {
                        p.CpuGeneration = "kabylake";
                        p.CpuGenerationLabel = "Intel 7ª Gen (Kaby Lake)";
                    }
                    break;
                case 165: // 0xA5 Comet Lake-H/S
                case 166: // 0xA6 Comet Lake-U
                    p.CpuGeneration = "cometlake";
                    p.CpuGenerationLabel = "Intel 10ª Gen (Comet Lake)";
                    break;
                case 126: // 0x7E Ice Lake-U/Y
                    p.CpuGeneration = "icelake";
                    p.CpuGenerationLabel = "Intel 10ª Gen Mobile (Ice Lake)";
                    break;
                case 140: // 0x8C Tiger Lake-U
                case 141: // 0x8D Tiger Lake-H
                    p.CpuGeneration = "tigerlake";
                    p.CpuGenerationLabel = "Intel 11ª Gen (Tiger Lake Iris Xe)";
                    break;
                case 167: // 0xA7 Rocket Lake-S
                    p.CpuGeneration = "rocketlake";
                    p.CpuGenerationLabel = "Intel 11ª Gen Desktop (Rocket Lake)";
                    break;
                case 190: // 0xBE Alder Lake-N / Twin Lake
                    p.CpuGeneration = "alderlake_n";
                    p.CpuGenerationLabel = "Intel 12ª Gen (Alder Lake-N / Twin Lake)";
                    break;
                case 151: // 0x97 Alder Lake-S
                case 154: // 0x9A Alder Lake-P/U/H
                    p.CpuGeneration = "alderlake";
                    p.CpuGenerationLabel = "Intel 12ª Gen (Alder Lake Híbrido)";
                    break;
                case 183: // 0xB7 Raptor Lake-S
                case 186: // 0xBA Raptor Lake-P/U/H
                case 191: // 0xBF Raptor Lake-S Refresh
                    p.CpuGeneration = "raptorlake";
                    p.CpuGenerationLabel = "Intel 13ª/14ª Gen (Raptor Lake Híbrido)";
                    break;
                default:
                    // Fallback by CPU brand string
                    if (Regex.IsMatch(name, @"11\d{2}G|11\d{3}H")) { p.CpuGeneration = "tigerlake"; p.CpuGenerationLabel = "Intel 11ª Gen (Tiger Lake)"; }
                    else if (Regex.IsMatch(name, @"10\d{2}G")) { p.CpuGeneration = "icelake"; p.CpuGenerationLabel = "Intel 10ª Gen (Ice Lake)"; }
                    else if (Regex.IsMatch(name, @"10\d{3}")) { p.CpuGeneration = "cometlake"; p.CpuGenerationLabel = "Intel 10ª Gen (Comet Lake)"; }
                    else if (Regex.IsMatch(name, @"\b(N95|N97|N100|N150|N200|N305)\b")) { p.CpuGeneration = "alderlake_n"; p.CpuGenerationLabel = "Intel Alder Lake-N"; }
                    else { p.CpuGeneration = "unknown"; p.CpuGenerationLabel = $"Intel Model 0x{p.CpuModel:X2}"; }
                    break;
            }
        }

        private static void ScanPnpAndPci(MachineProfile p)
        {
            var pciRx = new Regex(@"PCI\\VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})", RegexOptions.IgnoreCase);
            var hdaRx = new Regex(@"HDAUDIO\\FUNC_01&VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})", RegexOptions.IgnoreCase);
            bool foundI2cTouchpad = false;
            bool foundSmbusSynaptics = false;

            try
            {
                using (var s = new ManagementObjectSearcher("SELECT Name, PNPDeviceID, PNPClass, Service FROM Win32_PnPEntity"))
                {
                    foreach (ManagementObject obj in s.Get())
                    {
                        string pnpId = Convert.ToString(obj["PNPDeviceID"]) ?? "";
                        string name = Convert.ToString(obj["Name"]) ?? "";
                        string cls = Convert.ToString(obj["PNPClass"]) ?? "";
                        string pnpUp = pnpId.ToUpperInvariant();
                        string nameLow = name.ToLowerInvariant();

                        // 1. HDAudio Codec detection
                        var mh = hdaRx.Match(pnpId);
                        if (mh.Success)
                        {
                            string codecKey = (mh.Groups[1].Value + mh.Groups[2].Value).ToUpperInvariant();
                            if (!codecKey.StartsWith("8086") && !codecKey.StartsWith("10DE") && !codecKey.StartsWith("1002"))
                            {
                                p.AudioCodecId = codecKey;
                                if (AudioCodecDb.TryGetValue(codecKey, out var ce))
                                {
                                    p.AudioCodecName = ce.Name;
                                    string brandKey = p.OemPack.StartsWith("lenovo") ? "lenovo" : p.OemPack;
                                    if (ce.BrandLayouts != null && ce.BrandLayouts.TryGetValue(brandKey, out var bl) && bl.Length > 0)
                                    {
                                        p.AudioLayoutId = bl[0];
                                        p.AudioLayoutCandidates = bl.Concat(ce.Layouts).Distinct().ToList();
                                    }
                                    else
                                    {
                                        p.AudioLayoutId = ce.DefaultLayout;
                                        p.AudioLayoutCandidates = ce.Layouts.ToList();
                                    }
                                }
                                else
                                {
                                    p.AudioCodecName = $"HDA Codec {codecKey}";
                                }
                            }
                        }

                        // Intel SST DMIC detection
                        if (nameLow.Contains("intel") && (nameLow.Contains("smart sound") || nameLow.Contains("dmic") || nameLow.Contains("digital microphone")))
                            p.HasIntelSstDmic = true;

                        // Touchpad detection
                        if (p.IsLaptop)
                        {
                            if (pnpUp.Contains("HID\\") && (pnpUp.Contains("I2C") || pnpUp.Contains("ELAN") || pnpUp.Contains("SYNA") || pnpUp.Contains("DELL") || pnpUp.Contains("MSFT0001") || pnpUp.Contains("PNP0C50"))
                                && (nameLow.Contains("touch") || nameLow.Contains("i2c hid") || nameLow.Contains("trackpad") || nameLow.Contains("precision")))
                            {
                                foundI2cTouchpad = true;
                                p.TouchpadDetails = $"I2C HID ({name})";
                            }
                            else if (pnpUp.Contains("ACPI\\SYN") || pnpUp.Contains("ACPI\\LEN00") || nameLow.Contains("synaptics smbus"))
                            {
                                foundSmbusSynaptics = true;
                                if (!foundI2cTouchpad) p.TouchpadDetails = $"Synaptics SMBus/PS2 ({name})";
                            }
                        }

                        // PCI device matching
                        var mp = pciRx.Match(pnpId);
                        if (!mp.Success) continue;
                        string ven = mp.Groups[1].Value.ToUpperInvariant();
                        string dev = mp.Groups[2].Value.ToUpperInvariant();

                        // Display / GPU
                        if (cls.Equals("Display", StringComparison.OrdinalIgnoreCase))
                        {
                            if (ven == "8086")
                            {
                                p.HasIntelIgpu = true;
                                p.IntelIgpuDevId = dev;
                                p.IntelIgpuName = name;
                            }
                            else if (ven == "1002")
                            {
                                if (SupportedAmdPolarisVega.Contains(dev))
                                {
                                    p.HasSupportedAmdDgpu = true;
                                    p.AmdDgpuDevId = dev;
                                    p.AmdDgpuName = name;
                                }
                                else if (SupportedAmdNavi.Contains(dev))
                                {
                                    p.HasSupportedAmdDgpu = true;
                                    p.AmdDgpuDevId = dev;
                                    p.AmdDgpuName = name;
                                    p.AmdDgpuNeedsPikera = true;
                                }
                                else
                                {
                                    p.HasUnsupportedDgpu = true;
                                    p.UnsupportedDgpuName = name;
                                }
                            }
                            else if (ven == "10DE")
                            {
                                p.HasUnsupportedDgpu = true;
                                p.UnsupportedDgpuName = name;
                            }
                        }

                        // Thunderbolt 4 / USB4 NHI
                        if (ven == "8086" && ThunderboltNhiIds.Contains(dev))
                        {
                            p.HasThunderbolt4Nhi = true;
                            if (!p.ThunderboltNhiIds.Contains(dev))
                                p.ThunderboltNhiIds.Add(dev);
                        }

                        // Network (Wi-Fi & Ethernet)
                        if (cls.Equals("Net", StringComparison.OrdinalIgnoreCase))
                        {
                            bool isWifi = nameLow.Contains("wi-fi") || nameLow.Contains("wifi") || nameLow.Contains("wireless") || nameLow.Contains("ax2") || nameLow.Contains("ac 9") || nameLow.Contains("8265") || nameLow.Contains("7265");
                            if (isWifi)
                            {
                                if (ven == "8086") { p.WifiType = "intel"; p.WifiName = name; }
                                else if (ven == "14E4") { p.WifiType = "broadcom"; p.WifiName = name; }
                                else if (p.WifiType == "none") { p.WifiType = "unsupported"; p.WifiName = name; }
                            }
                            else if (!nameLow.Contains("virtual") && !nameLow.Contains("wan miniport") && !nameLow.Contains("tap-") && !nameLow.Contains("bluetooth"))
                            {
                                if (ven == "8086") { p.EthernetDriver = "IntelMausi.kext"; p.EthernetName = name; }
                                else if (ven == "10EC" && (dev == "8125" || dev == "3000")) { p.EthernetDriver = "LucyRTL8125Ethernet.kext"; p.EthernetName = name; }
                                else if (ven == "10EC" && (dev == "8168" || dev == "8111" || dev == "8161" || dev == "8169")) { p.EthernetDriver = "RealtekRTL8111.kext"; p.EthernetName = name; }
                                else if (ven == "1969") { p.EthernetDriver = "AtherosE2200Ethernet.kext"; p.EthernetName = name; }
                            }
                        }

                        // Card readers
                        if (ven == "10EC" && (dev == "522A" || dev == "5229" || dev == "5227" || dev == "5249" || dev == "525A" || dev == "5260" || dev == "5287"))
                            p.CardReaderType = "realtek";
                        else if (ven == "17A0" && (dev == "9750" || dev == "9755"))
                            p.CardReaderType = "genesys";
                    }
                }
            }
            catch { }

            // Check Bluetooth USB devices
            try
            {
                using (var s = new ManagementObjectSearcher("SELECT Name, PNPDeviceID FROM Win32_PnPEntity WHERE PNPClass='Bluetooth'"))
                {
                    foreach (ManagementObject obj in s.Get())
                    {
                        string pid = (Convert.ToString(obj["PNPDeviceID"]) ?? "").ToUpperInvariant();
                        string nm = (Convert.ToString(obj["Name"]) ?? "").ToLowerInvariant();
                        if (pid.Contains("VID_8087") || nm.Contains("intel")) p.HasIntelBluetooth = true;
                        else if (pid.Contains("VID_0A5C") || pid.Contains("VID_05AC") || nm.Contains("broadcom")) p.HasBroadcomBluetooth = true;
                    }
                }
            }
            catch { }

            if (p.IsLaptop)
            {
                if (p.OemPack == "lenovo_thinkpad" && foundSmbusSynaptics)
                    p.TouchpadBus = "smbus_synaptics";
                else if (foundI2cTouchpad)
                    p.TouchpadBus = "i2c_hid";
                else if (foundSmbusSynaptics)
                    p.TouchpadBus = "smbus_synaptics";
                else
                    p.TouchpadBus = "ps2";
            }
            else
            {
                p.TouchpadBus = "none";
                p.TouchpadDetails = "Desktop (teclado/mouse USB)";
            }
        }

        private static void ScanStorage(MachineProfile p)
        {
            try
            {
                using (var s = new ManagementObjectSearcher("SELECT Model, InterfaceType, PNPDeviceID FROM Win32_DiskDrive"))
                {
                    foreach (ManagementObject obj in s.Get())
                    {
                        string mod = (Convert.ToString(obj["Model"]) ?? "").ToUpperInvariant();
                        string pid = (Convert.ToString(obj["PNPDeviceID"]) ?? "").ToUpperInvariant();
                        if (pid.Contains("NVME") || mod.Contains("NVME") || mod.Contains("PC711") || mod.Contains("PM9"))
                            p.HasNvme = true;
                        if (mod.Contains("PC711") || mod.Contains("HFS512GDE9X073N") || mod.Contains("HFS256GDE9X073N") || mod.Contains("HFS001TDE9X073N"))
                            p.HasSkHynixPc711 = true;
                    }
                }
            }
            catch { }
        }

        private static void ScanSleepCapabilities(MachineProfile p)
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = "powercfg.exe",
                    Arguments = "/a",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    CreateNoWindow = true
                };
                using (var proc = Process.Start(psi))
                {
                    string outTxt = proc.StandardOutput.ReadToEnd();
                    proc.WaitForExit(4000);
                    // Look at the section before "not available" / "no disponibles"
                    string low = outTxt.ToLowerInvariant();
                    int notAvailIdx = low.IndexOf("not available");
                    if (notAvailIdx < 0) notAvailIdx = low.IndexOf("no están disponibles");
                    if (notAvailIdx < 0) notAvailIdx = low.IndexOf("no disponibles");
                    string availPart = notAvailIdx > 0 ? low.Substring(0, notAvailIdx) : low;

                    p.SupportsS3Sleep = availPart.Contains("(s3)");
                    p.OnlyModernStandbyS0ix = !p.SupportsS3Sleep && (availPart.Contains("s0") || availPart.Contains("modern"));
                }
            }
            catch
            {
                p.SupportsS3Sleep = true;
            }
        }

        private static void ClassifyCompatibility(MachineProfile p)
        {
            // Determine graphics backend & SMBIOS
            switch (p.CpuGeneration)
            {
                case "skylake":
                    p.GraphicsDriver = "WhateverGreen";
                    p.RecommendedSmbios = p.IsLaptop ? "MacBookPro14,1" : (p.HasSupportedAmdDgpu ? "iMac18,3" : "iMac18,1");
                    break;
                case "kabylake":
                    p.GraphicsDriver = "WhateverGreen";
                    p.RecommendedSmbios = p.IsLaptop ? "MacBookPro15,2" : (p.HasSupportedAmdDgpu ? "iMac18,3" : "iMac18,1");
                    break;
                case "coffeelake":
                    p.GraphicsDriver = "WhateverGreen";
                    p.RecommendedSmbios = p.IsLaptop ? "MacBookPro15,2" : "iMac19,1";
                    break;
                case "cometlake":
                    p.GraphicsDriver = "WhateverGreen";
                    p.RecommendedSmbios = p.IsLaptop ? "MacBookPro16,1" : "iMac20,1";
                    break;
                case "icelake":
                    p.GraphicsDriver = "WhateverGreen";
                    p.RecommendedSmbios = "MacBookPro16,2";
                    break;
                case "tigerlake":
                    p.GraphicsDriver = p.HasSupportedAmdDgpu && !p.IsLaptop ? "WhateverGreen" : "WhateverXe";
                    p.RequiresGraphicsRootPatch = p.GraphicsDriver == "WhateverXe";
                    p.RecommendedSmbios = p.IsLaptop || p.GraphicsDriver == "WhateverXe" ? "MacBookPro16,2" : "iMac20,1";
                    break;
                case "rocketlake":
                    p.GraphicsDriver = "WhateverGreen";
                    p.RecommendedSmbios = p.HasSupportedAmdDgpu ? "MacPro7,1" : "iMac20,1";
                    if (!p.HasSupportedAmdDgpu)
                        p.Warnings.Add("Rocket Lake iGPU (UHD 750) no tiene aceleración nativa en macOS; se recomienda una GPU AMD compatible.");
                    break;
                case "alderlake_n":
                    p.GraphicsDriver = "WhateverXe";
                    p.RequiresGraphicsRootPatch = true;
                    p.RecommendedSmbios = "MacBookPro16,2";
                    break;
                case "alderlake":
                case "raptorlake":
                    if (p.HasSupportedAmdDgpu && !p.IsLaptop)
                    {
                        p.GraphicsDriver = "WhateverGreen";
                        p.RequiresGraphicsRootPatch = false;
                        p.RecommendedSmbios = "MacPro7,1";
                    }
                    else
                    {
                        p.GraphicsDriver = "WhateverXe";
                        p.RequiresGraphicsRootPatch = true;
                        p.RecommendedSmbios = "MacBookPro16,2";
                        p.Warnings.Add("Alder/Raptor Lake iGPU usa WhateverXe experimental; en desktops se recomienda dGPU AMD (Polaris/Vega/Navi).");
                    }
                    break;
                default:
                    p.CompatibilityLevel = "UNSUPPORTED";
                    p.Warnings.Add($"CPU no soportado automáticamente ({p.CpuName}). Este generador universal soporta Intel 6ª a 14ª Gen.");
                    return;
            }

            if (p.HasUnsupportedDgpu)
                p.Notes.Add($"GPU dedicada no soportada ({p.UnsupportedDgpuName}) será desactivada automáticamente en macOS (-wegnoegpu) para usar tu Intel iGPU.");

            if (p.WifiType == "unsupported")
                p.Warnings.Add($"Wi-Fi ({p.WifiName}) no tiene driver nativo en macOS (usa Ethernet, tethering USB o cambia a tarjeta Intel AX200/AX201).");

            if (p.OnlyModernStandbyS0ix)
                p.Warnings.Add("Tu BIOS está en Modern Standby (S0ix) sin S3. Si tu BIOS tiene opción 'Sleep State -> Linux (S3)', actívala para suspensión perfecta.");

            if (p.HasThunderbolt4Nhi)
                p.Notes.Add($"Thunderbolt 4 / USB4 detectado ({string.Join(", ", p.ThunderboltNhiIds)}): se incluirá OpenUSB4.kext parcheado con soporte S3.");

            p.CompatibilityLevel = p.Warnings.Count > 0 ? "WARNING" : "COMPATIBLE";
        }
    }
}
