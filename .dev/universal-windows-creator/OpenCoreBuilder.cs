using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Xml.Linq;

namespace UniversalHackintoshCreator
{
    internal static class OpenCoreBuilder
    {
        private const string AppleNvramGuid = "7C436110-AB2A-4BBB-A880-FE41995C9F82";

        public static string BuildPersonalizedEfi(
            MachineProfile profile,
            string stagedLibraryRoot,
            string outputEfiRoot,
            string macserialPath,
            string ocvalidatePath,
            bool generateSmbios,
            Action<string> log)
        {
            string ocOut = Path.Combine(outputEfiRoot, "OC");
            string bootOut = Path.Combine(outputEfiRoot, "BOOT");
            string acpiOut = Path.Combine(ocOut, "ACPI");
            string kextsOut = Path.Combine(ocOut, "Kexts");
            string driversOut = Path.Combine(ocOut, "Drivers");
            string resourcesOut = Path.Combine(ocOut, "Resources");

            Directory.CreateDirectory(bootOut);
            Directory.CreateDirectory(acpiOut);
            Directory.CreateDirectory(kextsOut);
            Directory.CreateDirectory(driversOut);

            // 1. Copy OpenCore 1.0.8 core binaries, drivers, and PureMinimal theme
            string ocBase = Path.Combine(stagedLibraryRoot, "opencore");
            File.Copy(Path.Combine(ocBase, "BOOT", "BOOTx64.efi"), Path.Combine(bootOut, "BOOTx64.efi"), true);
            File.Copy(Path.Combine(ocBase, "OC", "OpenCore.efi"), Path.Combine(ocOut, "OpenCore.efi"), true);
            CopyDirectory(Path.Combine(ocBase, "OC", "Drivers"), driversOut);
            CopyDirectory(Path.Combine(ocBase, "OC", "Resources"), resourcesOut);

            // 2. Select & copy ACPI SSDTs + patches per Dortania / OpenCore 1.0.8 rules
            var acpiLib = Path.Combine(stagedLibraryRoot, "acpi");
            var selectedAmls = new List<Tuple<string, string, bool>>(); // (file, comment, enabled)
            var acpiPatches = new List<Tuple<string, byte[], byte[], int>>(); // (comment, find, replace, count)

            void AddAml(string file, string comment, bool enabled = true)
            {
                string src = Path.Combine(acpiLib, file);
                if (!File.Exists(src))
                {
                    log?.Invoke($"[AVISO] SSDT opcional no encontrado en biblioteca: {file}");
                    return;
                }
                if (selectedAmls.Any(x => x.Item1.Equals(file, StringComparison.OrdinalIgnoreCase))) return;
                File.Copy(src, Path.Combine(acpiOut, file), true);
                selectedAmls.Add(Tuple.Create(file, comment, enabled));
            }

            // CPU Power Management (PLUG)
            AddAml("SSDT-PLUG-DRTNIA.aml", "XCPM CPU Power Management (Dortania)");

            // EC + USBX
            if (profile.IsLaptop)
                AddAml("SSDT-EC-USBX-LAPTOP.aml", "Fake EC + USB Power Properties (Laptop)");
            else
                AddAml("SSDT-EC-USBX-DESKTOP.aml", "Fake EC + USB Power Properties (Desktop)");

            // AWAC / RTC clock fix for Coffee Lake / Comet Lake / Ice Lake / Tiger Lake / 12th-14th Gen
            bool needsAwac = profile.CpuGeneration != "skylake" && profile.CpuGeneration != "kabylake";
            if (needsAwac)
                AddAml("SSDT-AWAC.aml", "Disable AWAC and enable legacy RTC");

            // PMC for true 300-series Coffee Lake desktop NVRAM
            if (profile.CpuGeneration == "coffeelake" && !profile.IsLaptop)
                AddAml("SSDT-PMC.aml", "Native NVRAM support on 300-series");

            // Laptop Backlight (PNLF)
            if (profile.IsLaptop)
                AddAml("SSDT-PNLF.aml", "Internal LCD backlight control");

            // I2C Touchpad requires _OSI -> XOSI
            if (profile.IsLaptop && profile.TouchpadBus == "i2c_hid")
            {
                AddAml("SSDT-XOSI.aml", "Windows OSI spoofing for I2C HID touchpad");
                acpiPatches.Add(Tuple.Create(
                    "Change _OSI to XOSI (for SSDT-XOSI)",
                    Encoding.ASCII.GetBytes("_OSI"),
                    Encoding.ASCII.GetBytes("XOSI"),
                    0));
            }

            // S3 Instant-Wake GPRW patch (safe for ThinkPad and generic laptops with GPRW)
            if (profile.IsThinkPadT14Gen2)
            {
                AddAml("SSDT-GPRW.aml", "Prevent USB/PCI instant wake from S3 sleep");
                acpiPatches.Add(Tuple.Create(
                    "Rename GPRW to XPRW (S3 instant wake fix)",
                    new byte[] { 0x47, 0x50, 0x52, 0x57, 0x02 }, // GPRW, 2 args
                    new byte[] { 0x58, 0x50, 0x52, 0x57, 0x02 },
                    0));
                AddAml("SSDT-ECRW.aml", "ThinkPad EC read/write for YogaSMC, t14fan, t14kbl");
                AddAml("SSDT-TBTDMA-Off.aml", "Disabled by default (OpenUSB4 active)", !profile.HasThunderbolt4Nhi);
                AddAml("SSDT-WAK.aml", "ThinkPad S3 wake helper");
            }
            else if (profile.OemPack == "lenovo_thinkpad")
            {
                AddAml("SSDT-ECRW.aml", "ThinkPad EC read/write for YogaSMC");
            }

            // 3. Select & copy Kexts in strict OpenCore 1.0.8 dependency order
            var kextLib = Path.Combine(stagedLibraryRoot, "kexts");
            var kextEntries = new List<KextSpec>();

            void AddKext(string bundle, string comment, string minKernel = "", string maxKernel = "", bool enabled = true)
            {
                string src = Path.Combine(kextLib, bundle);
                if (!Directory.Exists(src))
                {
                    log?.Invoke($"[AVISO] Kext opcional no encontrado en biblioteca: {bundle}");
                    return;
                }
                if (kextEntries.Any(k => k.BundlePath.Equals(bundle, StringComparison.OrdinalIgnoreCase))) return;
                CopyDirectory(src, Path.Combine(kextsOut, bundle));
                string execRel = FindKextExecutable(Path.Combine(kextsOut, bundle));
                kextEntries.Add(new KextSpec
                {
                    BundlePath = bundle,
                    ExecutablePath = execRel,
                    PlistPath = "Contents/Info.plist",
                    Comment = comment,
                    MinKernel = minKernel,
                    MaxKernel = maxKernel,
                    Enabled = enabled
                });
            }

            void AddNestedKext(string parentBundle, string relSubBundle, string comment, string minKernel = "", bool enabled = true)
            {
                string fullSub = Path.Combine(kextsOut, parentBundle, relSubBundle.Replace('/', Path.DirectorySeparatorChar));
                if (!Directory.Exists(fullSub)) return;
                string bundlePath = parentBundle + "/" + relSubBundle.Replace('\\', '/');
                if (kextEntries.Any(k => k.BundlePath.Equals(bundlePath, StringComparison.OrdinalIgnoreCase))) return;
                string execRel = FindKextExecutable(fullSub);
                kextEntries.Add(new KextSpec
                {
                    BundlePath = bundlePath,
                    ExecutablePath = execRel,
                    PlistPath = "Contents/Info.plist",
                    Comment = comment,
                    MinKernel = minKernel,
                    MaxKernel = "",
                    Enabled = enabled
                });
            }

            // Core mandatory stack
            AddKext("Lilu.kext", "AcidAnthera Lilu patcher");
            AddKext("VirtualSMC.kext", "VirtualSMC emulator");
            AddKext("SMCProcessor.kext", "CPU thermal/sensor monitoring");
            if (profile.IsLaptop)
            {
                AddKext("SMCBatteryManager.kext", "Laptop battery status");
                AddKext("ECEnabler.kext", "Allows reading >8-bit EC fields without battery DSDT patches");
                AddKext("BrightnessKeys.kext", "Native laptop brightness hotkeys");
            }
            else
            {
                AddKext("SMCSuperIO.kext", "Desktop SuperIO fan/temp monitoring");
            }

            // Graphics: NEVER load WhateverGreen and WhateverXe simultaneously!
            bool useWhateverXe = profile.GraphicsDriver.Equals("WhateverXe", StringComparison.OrdinalIgnoreCase);
            if (useWhateverXe)
            {
                AddKext("AMFIAnchor.kext", "AMFI Anchor for WhateverXe userspace graphics bundles");
                AddKext("AMFIAnchorInjector.kext", "AMFI Anchor Injector");
                AddKext("WhateverXe.kext", "Intel Xe-LP GPU acceleration (Audio HDMI + HEVC + H.264 Pitch-Fix + VP9)");
            }
            else
            {
                AddKext("WhateverGreen.kext", "Intel Gen6-Gen10 iGPU & AMD Polaris/Vega/Navi GPU patches");
            }

            // Audio
            AddKext("AppleALC.kext", $"Native HDA Audio ({profile.AudioCodecName}, layout-id={profile.AudioLayoutId})");
            if (profile.HasIntelSstDmic && profile.CpuGeneration == "tigerlake")
                AddKext("IntelSSTDMIC.kext", "Intel Tiger Lake SST Digital Microphone");

            // Stability & Hybrid CPU
            AddKext("RestrictEvents.kext", "System Settings SIGBUS fix (revpatch=sbvmm, revcpu=0)");
            if (profile.CpuGeneration == "alderlake" || profile.CpuGeneration == "raptorlake")
                AddKext("CpuTopologyRebuild.kext", "P-Core / E-Core topology optimization for 12th-14th Gen Intel");
            AddKext("HibernationFixup.kext", "S3 sleep/wake stabilization");
            AddKext("RTCMemoryFixup.kext", "RTC CMOS bank protection");
            if (profile.HasNvme)
                AddKext("NVMeFix.kext", "NVMe power management and quirks");
            if (profile.HasSkHynixPc711)
                AddKext("PC711Probe.kext", "SK hynix PC711 NVMe stability fix");

            // USB mapping fallback (universal USBToolBox + UTBDefault for non-T14G2, exact USBMap for T14G2)
            if (profile.IsThinkPadT14Gen2)
            {
                AddKext("USBMap.kext", "ThinkPad T14 Gen 2 exact USB port map");
            }
            else
            {
                AddKext("USBToolBox.kext", "Universal USB controller port mapping engine");
                AddKext("UTBDefault.kext", "Safe default USB map (can be refined post-install)");
            }

            // Input / Keyboard / Touchpad
            if (profile.IsLaptop)
            {
                AddKext("VoodooPS2Controller.kext", "Laptop PS2 keyboard controller");
                AddNestedKext("VoodooPS2Controller.kext", "Contents/PlugIns/VoodooPS2Keyboard.kext", "PS2 Keyboard");
                if (profile.TouchpadBus == "ps2")
                {
                    AddNestedKext("VoodooPS2Controller.kext", "Contents/PlugIns/VoodooInput.kext", "MT2 Input (PS2)");
                    AddNestedKext("VoodooPS2Controller.kext", "Contents/PlugIns/VoodooPS2Trackpad.kext", "PS2 Trackpad");
                    AddNestedKext("VoodooPS2Controller.kext", "Contents/PlugIns/VoodooPS2Mouse.kext", "PS2 Mouse");
                }
                else if (profile.TouchpadBus == "smbus_synaptics")
                {
                    AddKext("VoodooSMBus.kext", "SMBus host controller");
                    AddKext("VoodooRMI.kext", "Synaptics RMI4 trackpad over SMBus");
                    AddNestedKext("VoodooRMI.kext", "Contents/PlugIns/VoodooInput.kext", "MT2 Input (RMI)");
                    AddNestedKext("VoodooRMI.kext", "Contents/PlugIns/RMISMBus.kext", "RMI SMBus transport");
                }
                else if (profile.TouchpadBus == "i2c_hid")
                {
                    AddKext("VoodooI2C.kext", "I2C touchpad core");
                    // OpenCore strict order: VoodooI2CServices, VoodooGPIO, VoodooInput BEFORE VoodooI2C!
                    // Reorder so plugins load BEFORE VoodooI2C.kext
                    var i2cMain = kextEntries.Last();
                    kextEntries.RemoveAt(kextEntries.Count - 1);
                    AddNestedKext("VoodooI2C.kext", "Contents/PlugIns/VoodooI2CServices.kext", "VoodooI2C Services");
                    AddNestedKext("VoodooI2C.kext", "Contents/PlugIns/VoodooGPIO.kext", "VoodooI2C GPIO");
                    AddNestedKext("VoodooI2C.kext", "Contents/PlugIns/VoodooInput.kext", "MT2 Input (I2C)");
                    kextEntries.Add(i2cMain);
                    AddKext("VoodooI2CHID.kext", "Precision I2C HID Touchpad satellite");
                }
            }

            // Ethernet
            if (!string.IsNullOrEmpty(profile.EthernetDriver) && profile.EthernetDriver != "none")
                AddKext(profile.EthernetDriver, $"Ethernet ({profile.EthernetName})");

            // Wi-Fi & Bluetooth
            if (profile.WifiType == "intel")
                AddKext("ForbiddenItlwm.kext", $"Intel Wi-Fi ({profile.WifiName})");
            if (profile.HasIntelBluetooth || profile.WifiType == "intel")
            {
                AddKext("IntelBluetoothFirmware.kext", "Intel Bluetooth firmware");
                AddKext("BlueToolFixup.kext", "macOS Monterey-Sequoia Bluetooth fix");
                AddKext("BTLEAdvFixup.kext", "Bluetooth LE Continuity fix");
            }
            else if (profile.HasBroadcomBluetooth)
            {
                AddKext("BlueToolFixup.kext", "macOS Bluetooth fix");
                AddKext("BrcmFirmwareData.kext", "Broadcom Bluetooth firmware");
                AddKext("BrcmPatchRAM3.kext", "Broadcom Bluetooth PatchRAM");
            }

            // Card Reader
            if (profile.CardReaderType == "realtek")
            {
                AddKext("RealtekCardReader.kext", "Realtek PCIe SD card reader");
                AddKext("RealtekCardReaderFriend.kext", "System Information SD card fix");
            }
            else if (profile.CardReaderType == "genesys")
            {
                AddKext("GenesysSDHC.kext", "Genesys Logic SD card reader");
            }

            // OEM Pack extras
            if (profile.OemPack == "lenovo_thinkpad")
                AddKext("YogaSMC.kext", "ThinkPad EC / Fn keys / battery charge thresholds");

            // Native Thunderbolt 4 / USB4 (OpenUSB4 v0.9.0 patched for S3 + ICM + Dual-NHI)
            if (profile.HasThunderbolt4Nhi)
                AddKext("OpenUSB4.kext", "Native Intel Thunderbolt 4 / USB4 (S3 + ICM + Dual-NHI patched)", "24.0.0");

            // 4. Generate SMBIOS using macserial.exe
            string serial = "C02000000000", mlb = "C0200000000000000", uuid = Guid.NewGuid().ToString().ToUpperInvariant();
            byte[] romBytes = GenerateAppleRom();
            if (generateSmbios && File.Exists(macserialPath))
            {
                var sm = RunMacSerial(macserialPath, profile.RecommendedSmbios);
                serial = sm.Item1;
                mlb = sm.Item2;
                log?.Invoke($"[OK] SMBIOS generado: {profile.RecommendedSmbios} | Serial={serial}");
            }

            // 5. Build config.plist (accelerated daily) + config-install.plist (safe first boot) + config-safe-vesa.plist
            string baseTemplate = Path.Combine(stagedLibraryRoot, "templates", "config-base.plist");
            string dailyCfgPath = Path.Combine(ocOut, "config.plist");
            string installCfgPath = Path.Combine(ocOut, "config-install.plist");
            string safeCfgPath = Path.Combine(ocOut, "config-safe-vesa.plist");

            WriteOpenCoreConfig(baseTemplate, dailyCfgPath, profile, selectedAmls, acpiPatches, kextEntries, serial, mlb, uuid, romBytes, ModeKind.Daily);
            WriteOpenCoreConfig(baseTemplate, installCfgPath, profile, selectedAmls, acpiPatches, kextEntries, serial, mlb, uuid, romBytes, ModeKind.Install);
            WriteOpenCoreConfig(baseTemplate, safeCfgPath, profile, selectedAmls, acpiPatches, kextEntries, serial, mlb, uuid, romBytes, ModeKind.SafeVesa);

            // 6. Validate EVERY generated config with ocvalidate.exe (OpenCore 1.0.8)!
            if (File.Exists(ocvalidatePath))
            {
                foreach (string cfg in new[] { dailyCfgPath, installCfgPath, safeCfgPath })
                {
                    var res = RunProcess(ocvalidatePath, $"\"{cfg}\"");
                    if (res.Item1 != 0)
                        throw new Exception($"ocvalidate 1.0.8 rechazó {Path.GetFileName(cfg)}:\n{res.Item2}");
                    log?.Invoke($"[OK] ocvalidate 1.0.8: {Path.GetFileName(cfg)} -> 0 errores");
                }
            }

            return serial;
        }

        private enum ModeKind { Daily, Install, SafeVesa }

        private sealed class KextSpec
        {
            public string BundlePath;
            public string ExecutablePath;
            public string PlistPath;
            public string Comment;
            public string MinKernel;
            public string MaxKernel;
            public bool Enabled;
        }

        private static void WriteOpenCoreConfig(
            string templatePath,
            string outPath,
            MachineProfile p,
            List<Tuple<string, string, bool>> amls,
            List<Tuple<string, byte[], byte[], int>> acpiPatches,
            List<KextSpec> kexts,
            string serial, string mlb, string uuid, byte[] rom,
            ModeKind mode)
        {
            var doc = XDocument.Load(templatePath, LoadOptions.PreserveWhitespace);
            var rootDict = doc.Root.Element("dict");

            // --- ACPI -> Add ---
            var acpiDict = GetDictValue(rootDict, "ACPI");
            var acpiAdd = GetArrayValue(acpiDict, "Add");
            acpiAdd.RemoveAll();
            foreach (var a in amls)
            {
                acpiAdd.Add(MakeDict(
                    ("Comment", new XElement("string", a.Item2)),
                    ("Enabled", new XElement(a.Item3 ? "true" : "false")),
                    ("Path", new XElement("string", a.Item1))
                ));
            }

            // --- ACPI -> Patch ---
            var acpiPatchArr = GetArrayValue(acpiDict, "Patch");
            acpiPatchArr.RemoveAll();
            foreach (var pat in acpiPatches)
            {
                acpiPatchArr.Add(MakeDict(
                    ("Base", new XElement("string", "")),
                    ("BaseSkip", new XElement("integer", "0")),
                    ("Comment", new XElement("string", pat.Item1)),
                    ("Count", new XElement("integer", pat.Item4.ToString())),
                    ("Enabled", new XElement("true")),
                    ("Find", new XElement("data", Convert.ToBase64String(pat.Item2))),
                    ("Limit", new XElement("integer", "0")),
                    ("Mask", new XElement("data", "")),
                    ("OemTableId", new XElement("data", "")),
                    ("Replace", new XElement("data", Convert.ToBase64String(pat.Item3))),
                    ("ReplaceMask", new XElement("data", "")),
                    ("Skip", new XElement("integer", "0")),
                    ("TableLength", new XElement("integer", "0")),
                    ("TableSignature", new XElement("data", Convert.ToBase64String(Encoding.ASCII.GetBytes("DSDT"))))
                ));
            }

            // --- DeviceProperties -> Add ---
            var dpDict = GetDictValue(rootDict, "DeviceProperties");
            var dpAdd = GetDictValue(dpDict, "Add");
            dpAdd.RemoveAll();

            // Audio layout-id
            var audioProps = new List<(string, XElement)>
            {
                ("layout-id", new XElement("integer", p.AudioLayoutId.ToString()))
            };
            SetDictEntry(dpAdd, "PciRoot(0x0)/Pci(0x1F,0x3)", MakeDict(audioProps.ToArray()));

            // Graphics DeviceProperties
            if (p.HasIntelIgpu && mode != ModeKind.SafeVesa)
            {
                var gfxProps = new List<(string, XElement)>();
                bool isWex = p.GraphicsDriver.Equals("WhateverXe", StringComparison.OrdinalIgnoreCase);

                if (isWex)
                {
                    if (mode == ModeKind.Daily)
                    {
                        gfxProps.Add(("framebuffer-patch-enable", HexData("01000000")));
                        gfxProps.Add(("framebuffer-stolenmem", HexData("0000C003")));
                        gfxProps.Add(("model", new XElement("string", "Intel Iris Xe Graphics")));
                    }
                }
                else
                {
                    // WhateverGreen Dortania AAPL,ig-platform-id matrix
                    string plat = "", devId = "", stolen = "00003001", fbmem = "00009000";
                    bool headless = !p.IsLaptop && p.HasSupportedAmdDgpu;
                    switch (p.CpuGeneration)
                    {
                        case "skylake":
                        case "kabylake":
                            plat = headless ? "03001259" : (p.IsLaptop ? "00001B59" : "00001259");
                            devId = headless ? "12590000" : (p.IsLaptop ? "16590000" : "12590000");
                            break;
                        case "coffeelake":
                        case "cometlake":
                            plat = headless ? "0300913E" : (p.IsLaptop ? "00009B3E" : "07009B3E");
                            break;
                        case "icelake":
                            plat = p.IsLaptop ? "0000528A" : "0100528A";
                            break;
                    }
                    if (!string.IsNullOrEmpty(plat))
                    {
                        gfxProps.Add(("AAPL,ig-platform-id", HexData(plat)));
                        if (!string.IsNullOrEmpty(devId))
                            gfxProps.Add(("device-id", HexData(devId)));
                        if (!headless)
                        {
                            gfxProps.Add(("framebuffer-patch-enable", HexData("01000000")));
                            gfxProps.Add(("framebuffer-stolenmem", HexData(stolen)));
                            gfxProps.Add(("framebuffer-fbmem", HexData(fbmem)));
                        }
                    }
                }

                if (gfxProps.Count > 0)
                    SetDictEntry(dpAdd, "PciRoot(0x0)/Pci(0x2,0x0)", MakeDict(gfxProps.ToArray()));
            }

            // --- Kernel -> Add ---
            var kernelDict = GetDictValue(rootDict, "Kernel");
            var kAdd = GetArrayValue(kernelDict, "Add");
            kAdd.RemoveAll();
            foreach (var k in kexts)
            {
                bool en = k.Enabled;
                // In SafeVesa / Install mode for WhateverXe, disable WhateverXe + OpenUSB4 so VESA installer boots 100% cleanly!
                if ((mode == ModeKind.Install || mode == ModeKind.SafeVesa) &&
                    p.GraphicsDriver.Equals("WhateverXe", StringComparison.OrdinalIgnoreCase) &&
                    (k.BundlePath.Equals("WhateverXe.kext", StringComparison.OrdinalIgnoreCase) ||
                     k.BundlePath.Equals("OpenUSB4.kext", StringComparison.OrdinalIgnoreCase)))
                {
                    en = false;
                }
                if (mode == ModeKind.SafeVesa && k.BundlePath.Equals("OpenUSB4.kext", StringComparison.OrdinalIgnoreCase))
                    en = false;

                kAdd.Add(MakeDict(
                    ("Arch", new XElement("string", "x86_64")),
                    ("BundlePath", new XElement("string", k.BundlePath)),
                    ("Comment", new XElement("string", k.Comment)),
                    ("Enabled", new XElement(en ? "true" : "false")),
                    ("ExecutablePath", new XElement("string", k.ExecutablePath ?? "")),
                    ("MaxKernel", new XElement("string", k.MaxKernel ?? "")),
                    ("MinKernel", new XElement("string", k.MinKernel ?? "")),
                    ("PlistPath", new XElement("string", k.PlistPath))
                ));
            }

            // --- Kernel -> Emulate (Rocket / Alder / Raptor Lake CPUID spoof to Comet Lake 0x0A0655) ---
            var kEmu = GetDictValue(kernelDict, "Emulate");
            bool needsCpuid = p.CpuGeneration == "rocketlake" || p.CpuGeneration == "alderlake_n" || p.CpuGeneration == "alderlake" || p.CpuGeneration == "raptorlake";
            SetDictEntry(kEmu, "Cpuid1Data", needsCpuid ? HexData("55060A00000000000000000000000000") : new XElement("data", ""));
            SetDictEntry(kEmu, "Cpuid1Mask", needsCpuid ? HexData("FFFFFFFF000000000000000000000000") : new XElement("data", ""));

            // --- Kernel -> Quirks ---
            var kQuirks = GetDictValue(kernelDict, "Quirks");
            bool provCpu = p.CpuGeneration == "tigerlake" || needsCpuid;
            SetDictEntry(kQuirks, "ProvideCurrentCpuInfo", new XElement(provCpu ? "true" : "false"));
            SetDictEntry(kQuirks, "LapicKernelPanic", new XElement(p.IsHpLaptop ? "true" : "false"));
            SetDictEntry(kQuirks, "DisableIoMapper", new XElement("true"));
            SetDictEntry(kQuirks, "AppleXcpmCfgLock", new XElement("true"));

            // --- NVRAM -> boot-args ---
            var nvramDict = GetDictValue(rootDict, "NVRAM");
            var nvAdd = GetDictValue(nvramDict, "Add");
            var appleNv = GetDictValue(nvAdd, AppleNvramGuid);

            var args = new List<string> { "keepsyms=1", "debug=0x100" };
            if (mode == ModeKind.Install || mode == ModeKind.SafeVesa)
                args.Add("-v");

            // RestrictEvents Sequoia 15.8.x System Settings SIGBUS safety (NEVER revcpuname!)
            args.Add("revpatch=sbvmm");
            args.Add("revcpu=0");

            if (p.HasUnsupportedDgpu)
                args.Add("-wegnoegpu");
            if (p.HasSupportedAmdDgpu && p.AmdDgpuNeedsPikera)
                args.Add("agdpmod=pikera");

            bool isWexMode = p.GraphicsDriver.Equals("WhateverXe", StringComparison.OrdinalIgnoreCase);
            if (isWexMode)
            {
                if (mode == ModeKind.Daily)
                {
                    args.AddRange(new[] { "-allow3d", "-disablegfxfirmware", "-igfxdvmt" });
                    if (p.CpuGeneration == "tigerlake")
                    {
                        args.Add(p.IsLaptop ? "-wex-tgl-edp-keep" : "-wex-no-edp");
                        args.AddRange(new[]
                        {
                            "-nodisplaysleepDC6", "-noDC9", "dc6config=0",
                            "-wex-tgl-hdmi-audio", "-wex-hevc-enc", "-wex-tglva-pitch-fix", "-wex-vp9-vt"
                        });
                    }
                    else if (!p.IsLaptop)
                    {
                        args.Add("-wex-no-edp");
                    }
                }
                else
                {
                    args.Add("-igfxvesa");
                }
            }
            else if (mode == ModeKind.SafeVesa)
            {
                args.Add("-igfxvesa");
            }
            else if (p.CpuGeneration == "icelake")
            {
                args.Add("-igfxblr");
            }

            if (p.HasIntelSstDmic && p.CpuGeneration == "tigerlake")
                args.Add("-sstdmiclayout=1");
            if (p.WifiType == "intel")
                args.AddRange(new[] { "-btleadv", "-btleadvnodupfilter", "-itlwmlidwake", "-itlawdlamsdurx", "-itlawdlamsdutx", "-itlwmamsdutx" });
            if (p.IsLaptop)
                args.AddRange(new[] { "rtcfx_exclude=80-AB", "-hbfxbeta", "hbfx-ahbm=5" });
            if (mode == ModeKind.SafeVesa)
                args.Add("-openusb4_off");

            SetDictEntry(appleNv, "boot-args", new XElement("string", string.Join(" ", args.Distinct())));
            // WhateverXe requires AMFI/SIP flags (03080000) for Phase 1/2 userspace VA bundles; WhateverGreen stays SIP enabled (00000000)
            SetDictEntry(appleNv, "csr-active-config", HexData(isWexMode ? "03080000" : "00000000"));

            // --- PlatformInfo -> Generic ---
            var piDict = GetDictValue(rootDict, "PlatformInfo");
            var genDict = GetDictValue(piDict, "Generic");
            SetDictEntry(genDict, "SystemProductName", new XElement("string", p.RecommendedSmbios));
            SetDictEntry(genDict, "SystemSerialNumber", new XElement("string", serial));
            SetDictEntry(genDict, "MLB", new XElement("string", mlb));
            SetDictEntry(genDict, "SystemUUID", new XElement("string", uuid));
            SetDictEntry(genDict, "ROM", new XElement("data", Convert.ToBase64String(rom)));

            var settings = new System.Xml.XmlWriterSettings
            {
                Encoding = new UTF8Encoding(false),
                Indent = true,
                IndentChars = "\t",
                NewLineChars = "\n"
            };
            using (var xw = System.Xml.XmlWriter.Create(outPath, settings))
                doc.Save(xw);
        }

        private static XElement HexData(string hex)
        {
            byte[] bytes = new byte[hex.Length / 2];
            for (int i = 0; i < bytes.Length; i++)
                bytes[i] = Convert.ToByte(hex.Substring(i * 2, 2), 16);
            return new XElement("data", Convert.ToBase64String(bytes));
        }

        private static XElement MakeDict(params (string key, XElement val)[] pairs)
        {
            var d = new XElement("dict");
            foreach (var (k, v) in pairs)
            {
                d.Add(new XElement("key", k));
                d.Add(v);
            }
            return d;
        }

        private static XElement GetDictValue(XElement dict, string key)
        {
            var k = dict.Elements("key").FirstOrDefault(e => e.Value == key);
            var next = k?.ElementsAfterSelf().FirstOrDefault();
            if (next != null && next.Name == "dict") return next;
            var nd = new XElement("dict");
            dict.Add(new XElement("key", key), nd);
            return nd;
        }

        private static XElement GetArrayValue(XElement dict, string key)
        {
            var k = dict.Elements("key").FirstOrDefault(e => e.Value == key);
            var next = k?.ElementsAfterSelf().FirstOrDefault();
            if (next != null && next.Name == "array") return next;
            var na = new XElement("array");
            dict.Add(new XElement("key", key), na);
            return na;
        }

        private static void SetDictEntry(XElement dict, string key, XElement val)
        {
            var k = dict.Elements("key").FirstOrDefault(e => e.Value == key);
            var next = k?.ElementsAfterSelf().FirstOrDefault();
            if (next != null)
                next.ReplaceWith(val);
            else
                dict.Add(new XElement("key", key), val);
        }

        private static string FindKextExecutable(string kextDir)
        {
            string macosDir = Path.Combine(kextDir, "Contents", "MacOS");
            if (!Directory.Exists(macosDir)) return "";
            var files = Directory.GetFiles(macosDir).Where(f => !Path.GetFileName(f).StartsWith(".")).ToArray();
            if (files.Length == 0) return "";
            return "Contents/MacOS/" + Path.GetFileName(files[0]);
        }

        private static byte[] GenerateAppleRom()
        {
            byte[] rom = new byte[6];
            using (var rng = RandomNumberGenerator.Create())
            {
                byte[] r3 = new byte[3];
                rng.GetBytes(r3);
                rom[0] = 0x3C; rom[1] = 0x22; rom[2] = 0xFB;
                rom[3] = r3[0]; rom[4] = r3[1]; rom[5] = r3[2];
            }
            return rom;
        }

        private static Tuple<string, string> RunMacSerial(string macserialPath, string model)
        {
            var res = RunProcess(macserialPath, $"-m {model} -n 1");
            string line = res.Item2.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
                .FirstOrDefault(l => l.Contains("|"));
            if (string.IsNullOrEmpty(line))
                throw new Exception("macserial.exe falló: " + res.Item2);
            var parts = line.Split('|');
            return Tuple.Create(parts[0].Trim(), parts[1].Trim());
        }

        private static Tuple<int, string> RunProcess(string exe, string args)
        {
            var psi = new ProcessStartInfo
            {
                FileName = exe,
                Arguments = args,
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
                return Tuple.Create(proc.ExitCode, stdout + "\n" + stderr);
            }
        }

        private static void CopyDirectory(string src, string dst)
        {
            if (!Directory.Exists(src)) return;
            Directory.CreateDirectory(dst);
            foreach (string file in Directory.GetFiles(src))
            {
                string name = Path.GetFileName(file);
                if (name.StartsWith("._")) continue;
                File.Copy(file, Path.Combine(dst, name), true);
            }
            foreach (string dir in Directory.GetDirectories(src))
            {
                string name = Path.GetFileName(dir);
                CopyDirectory(dir, Path.Combine(dst, name));
            }
        }
    }
}
