// ============================================================================
//  ThinkPad T14 Gen 2 Intel — Instalador Gráfico Nativo (macOS Cocoa / JXA)
//  Cero dependencias externas: funciona en cualquier macOS recién instalado.
// ============================================================================

ObjC.import("Cocoa");
ObjC.import("Foundation");
ObjC.import("stdlib");

function shQuote(str) {
  return "'" + String(str).replace(/'/g, "'\\''") + "'";
}

function makeRect(x, y, w, h) {
  return $.NSMakeRect(x, y, w, h);
}

function makeLabel(text, x, y, w, h, fontSize, isBold, secondary) {
  var tf = $.NSTextField.alloc.initWithFrame(makeRect(x, y, w, h));
  tf.stringValue = $(text);
  tf.bezeled = false;
  tf.drawsBackground = false;
  tf.editable = false;
  tf.selectable = true;
  tf.lineBreakMode = $.NSLineBreakByWordWrapping;
  if (isBold) {
    tf.font = $.NSFont.boldSystemFontOfSize(fontSize);
  } else {
    tf.font = $.NSFont.systemFontOfSize(fontSize);
  }
  if (secondary) {
    tf.textColor = $.NSColor.secondaryLabelColor;
  } else {
    tf.textColor = $.NSColor.labelColor;
  }
  return tf;
}

function makeButton(title, x, y, w, h, target, action, isPrimary) {
  var btn = $.NSButton.alloc.initWithFrame(makeRect(x, y, w, h));
  btn.title = $(title);
  btn.bezelStyle = $.NSBezelStyleRounded;
  btn.target = target;
  btn.action = action;
  if (isPrimary) {
    btn.keyEquivalent = $("\r");
  }
  return btn;
}

function makeCheckbox(title, x, y, w, h, checked) {
  var cb = $.NSButton.alloc.initWithFrame(makeRect(x, y, w, h));
  cb.setButtonType($.NSButtonTypeSwitch);
  cb.title = $(title);
  cb.state = checked ? $.NSControlStateValueOn : $.NSControlStateValueOff;
  return cb;
}

function makePopup(x, y, w, h) {
  var pop = $.NSPopUpButton.alloc.initWithFramePullsDown(makeRect(x, y, w, h), false);
  return pop;
}

function run(argv) {
  var smokeTest = false;
  var rootDir = "";
  if (argv && argv.length > 0) {
    for (var a = 0; a < argv.length; a++) {
      var val = String(argv[a]);
      if (val === "--smoke-test") {
        smokeTest = true;
      } else if (!rootDir) {
        rootDir = val;
      }
    }
  }
  var fm = $.NSFileManager.defaultManager;
  if (!rootDir || !fm.fileExistsAtPath($(rootDir + "/tools/t14-gui-helper.sh"))) {
    // Fallback al directorio de trabajo actual
    rootDir = ObjC.unwrap(fm.currentDirectoryPath);
  }
  var helperPath = rootDir + "/tools/t14-gui-helper.sh";

  var app = $.NSApplication.sharedApplication;
  app.setActivationPolicy($.NSApplicationActivationPolicyRegular);

  // Aplicación StandardAdditions para ejecutar shell y solicitar permisos nativos
  var currentApp = Application.currentApplication();
  currentApp.includeStandardAdditions = true;

  // Estado compartido de discos y controles UI
  var state = {
    usbDisks: [],
    allDisks: [],
    busy: false,
    // Referencias a controles
    win: null,
    tabView: null,
    lblSysInfo: null,
    lblHdmiInfo: null,
    lblRec: null,
    popUsb: null,
    cbUsbSmbios: null,
    popPhase1Disk: null,
    cbHidpi: null,
    cbPmset: null,
    cbAntiUpdate: null,
    cbBluetooth: null,
    cbCapsLock: null,
    cbDaemons: null,
    popSsdDisk: null,
    popProfile: null,
    cbPreserveSmbios: null,
    txtLog: null,
    spinner: null,
    lblProgress: null
  };

  function flushUI() {
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05));
  }

  function appendLog(msg) {
    if (!state.txtLog) return;
    var text = String(msg).replace(/\r\n|\r/g, "\n");
    if (!text.endsWith("\n")) text += "\n";
    var cur = ObjC.unwrap(state.txtLog.string) || "";
    var next = cur + text;
    state.txtLog.string = $(next);
    state.txtLog.font = $.NSFont.fontWithNameSize($("Menlo"), 11);
    state.txtLog.textColor = $.NSColor.labelColor;
    var endRange = $.NSMakeRange(state.txtLog.string.length, 0);
    state.txtLog.scrollRangeToVisible(endRange);
    flushUI();
  }

  function setBusy(busy, labelText) {
    state.busy = busy;
    if (state.lblProgress) {
      state.lblProgress.stringValue = $(labelText || (busy ? "Ejecutando..." : "Listo"));
    }
    if (state.spinner) {
      if (busy) {
        state.spinner.hidden = false;
        state.spinner.startAnimation(null);
      } else {
        state.spinner.stopAnimation(null);
        state.spinner.hidden = true;
      }
    }
    flushUI();
  }

  function showAlert(title, message, isWarning) {
    var alert = $.NSAlert.alloc.init;
    alert.messageText = $(title);
    alert.informativeText = $(message);
    alert.alertStyle = isWarning ? $.NSAlertStyleWarning : $.NSAlertStyleInformational;
    alert.addButtonWithTitle($("Aceptar"));
    alert.runModal;
  }

  function confirmAction(title, message, okTitle) {
    var alert = $.NSAlert.alloc.init;
    alert.messageText = $(title);
    alert.informativeText = $(message);
    alert.alertStyle = $.NSAlertStyleWarning;
    alert.addButtonWithTitle($(okTitle || "Continuar"));
    alert.addButtonWithTitle($("Cancelar"));
    return alert.runModal === $.NSAlertFirstButtonReturn;
  }

  function execHelper(args, requireAdmin, statusText) {
    if (state.busy) {
      showAlert("Operación en curso", "Espera a que termine la tarea actual.", true);
      return null;
    }
    var cmd = "/bin/zsh " + shQuote(helperPath);
    for (var i = 0; i < args.length; i++) {
      cmd += " " + shQuote(args[i]);
    }
    cmd += " 2>&1";

    setBusy(true, statusText || "Ejecutando tarea...");
    appendLog("▶ " + (statusText || args.join(" ")));

    try {
      var out = requireAdmin
        ? currentApp.doShellScript(cmd, { administratorPrivileges: true })
        : currentApp.doShellScript(cmd);
      if (out && String(out).length > 0) {
        appendLog(String(out));
      }
      setBusy(false, "Completado");
      return String(out || "");
    } catch (e) {
      var errMsg = String(e && e.message ? e.message : e);
      if (errMsg.indexOf("-128") !== -1 || errMsg.indexOf("User canceled") !== -1) {
        appendLog("[CANCELADO] Autenticación cancelada por el usuario.");
        setBusy(false, "Cancelado");
      } else {
        appendLog("[ERROR] " + errMsg);
        setBusy(false, "Error");
        showAlert("Ocurrió un error", errMsg, true);
      }
      return null;
    }
  }

  function parseDiskLines(raw) {
    var result = [];
    if (!raw) return result;
    var lines = raw.split(/\r\n|\r|\n/);
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line) continue;
      var parts = line.split("|");
      if (parts.length >= 3) {
        result.push({ dev: parts[0], loc: parts[1], label: parts.slice(2).join("|") });
      }
    }
    return result;
  }

  function populatePopup(popup, items, emptyText) {
    popup.removeAllItems;
    if (!items || items.length === 0) {
      popup.addItemWithTitle($(emptyText));
      popup.enabled = false;
    } else {
      for (var i = 0; i < items.length; i++) {
        popup.addItemWithTitle($(items[i].label));
      }
      popup.enabled = true;
    }
  }

  function refreshSystemAndDisks(selectRecommendedTab) {
    setBusy(true, "Analizando sistema y particiones...");
    try {
      var rawStatus = currentApp.doShellScript("/bin/zsh " + shQuote(helperPath) + " status 2>&1");
      var kv = {};
      rawStatus.split(/\r\n|\r|\n/).forEach(function (l) {
        var idx = l.indexOf("=");
        if (idx > 0) kv[l.slice(0, idx)] = l.slice(idx + 1);
      });
      state.lblSysInfo.stringValue = $(
        "macOS " + (kv.OS_VER || "?") + "  •  SMBIOS: " + (kv.MODEL || "?") + "  •  GPU: " + (kv.GPU_STATUS || "?")
      );
      state.lblHdmiInfo.stringValue = $("Audio HDMI: " + (kv.HDMI_AUDIO || "?"));
      state.lblRec.stringValue = $(kv.RECOMMENDATION || "");

      if (selectRecommendedTab && kv.IS_ACCEL === "0") {
        state.tabView.selectTabViewItemAtIndex(1);
      }
    } catch (e) {
      state.lblSysInfo.stringValue = $("No se pudo leer el estado del sistema.");
    }

    try {
      var rawUsb = currentApp.doShellScript("/bin/zsh " + shQuote(helperPath) + " list-disks usb 2>&1");
      state.usbDisks = parseDiskLines(rawUsb);
    } catch (e) {
      state.usbDisks = [];
    }
    try {
      var rawAll = currentApp.doShellScript("/bin/zsh " + shQuote(helperPath) + " list-disks all 2>&1");
      state.allDisks = parseDiskLines(rawAll);
    } catch (e) {
      state.allDisks = [];
    }

    populatePopup(state.popUsb, state.usbDisks, "Conecta un USB (FAT32 o EFI) y pulsa Refrescar");
    populatePopup(state.popPhase1Disk, state.allDisks, "No se detectaron particiones EFI/FAT32");
    populatePopup(state.popSsdDisk, state.allDisks, "No se detectaron particiones EFI/FAT32");
    setBusy(false, "Listo");
  }

  // Controlador ObjC para manejar botones y eventos de ventana
  ObjC.registerSubclass({
    name: "T14GuiController",
    superclass: "NSObject",
    methods: {
      "windowWillClose:": {
        types: ["void", ["id"]],
        implementation: function () {
          app.terminate(null);
        }
      },
      "refreshAll:": {
        types: ["void", ["id"]],
        implementation: function () {
          appendLog("── Actualizando estado del sistema y discos conectados ──");
          refreshSystemAndDisks(false);
        }
      },
      "runPrepareUsb:": {
        types: ["void", ["id"]],
        implementation: function () {
          if (state.usbDisks.length === 0) {
            showAlert("Sin USB detectado", "Conecta una memoria USB formateada en FAT32 (o con partición EFI) y pulsa 'Refrescar'.", true);
            return;
          }
          var idx = state.popUsb.indexOfSelectedItem;
          var disk = state.usbDisks[idx];
          var genSmbios = state.cbUsbSmbios.state === $.NSControlStateValueOn ? "1" : "0";
          var msg =
            "Se instalará OpenCore 1.0.8 en:\n\n  " + disk.label + "\n\n" +
            "• Activará config-install.plist (VESA + verbose) para la primera instalación.\n" +
            "• Guardará config-acelerado.plist listo para Fase 2.\n" +
            "• Respaldará cualquier EFI/OC previo en el USB.";
          if (!confirmAction("¿Preparar USB de Primera Instalación?", msg, "Preparar USB")) return;

          var out = execHelper(["prepare-usb", disk.dev, genSmbios], true, "Preparando USB de primera instalación (" + disk.dev + ")...");
          if (out !== null) {
            showAlert("¡USB Listo!", "El USB quedó configurado con config-install.plist para la primera instalación de macOS.", false);
            refreshSystemAndDisks(false);
          }
        }
      },
      "runWexGfx:": {
        types: ["void", ["id"]],
        implementation: function () {
          var msg =
            "Descargará (si no existe localmente) e instalará WhateverXe-Graphics-0.4.6.pkg en macOS.\n\n" +
            "Nota: Después de instalar este paquete, activa el EFI acelerado y APAGA el ThinkPad por completo antes de volver a encenderlo.";
          if (!confirmAction("Instalar Drivers Gráficos (Fase 1)", msg, "Instalar Drivers")) return;

          var out = execHelper(["install-wex-graphics"], true, "Instalando WhateverXe-Graphics-0.4.6.pkg...");
          if (out !== null) {
            showAlert("Drivers Instalados", "WhateverXe-Graphics 0.4.6 se instaló correctamente.\n\nAhora haz clic en '2) Activar EFI Acelerado + Audio HDMI' y luego APAGA por completo y vuelve a encender.", false);
          }
        }
      },
      "runPhase1Switch:": {
        types: ["void", ["id"]],
        implementation: function () {
          if (state.allDisks.length === 0) {
            showAlert("Sin disco EFI", "No se detectó ninguna partición EFI o USB.", true);
            return;
          }
          var idx = state.popPhase1Disk.indexOfSelectedItem;
          var disk = state.allDisks[idx];
          var msg =
            "Se activará el perfil acelerado (Iris Xe + Audio HDMI + Hotplug) en:\n\n  " + disk.label + "\n\n" +
            "• Conservará tu SMBIOS actual del disco.\n" +
            "• Respaldará tu EFI/OC anterior y NO tocará EFI/Microsoft.";
          if (!confirmAction("Activar EFI Acelerado + Audio HDMI", msg, "Activar EFI")) return;

          var out = execHelper(["install-efi", disk.dev, "normal", "1"], true, "Activando EFI acelerado con Audio HDMI en " + disk.dev + "...");
          if (out !== null) {
            showAlert("EFI Acelerado Activado", "Listo. APAGA tu ThinkPad por completo (Menú Apple → Apagar) y vuelve a encender para entrar con aceleración Metal y Audio HDMI.", false);
          }
        }
      },
      "runPostInstall:": {
        types: ["void", ["id"]],
        implementation: function () {
          var selected = [];
          if (state.cbHidpi.state === $.NSControlStateValueOn) selected.push("hidpi");
          if (state.cbPmset.state === $.NSControlStateValueOn) selected.push("pmset");
          if (state.cbAntiUpdate.state === $.NSControlStateValueOn) selected.push("antiupdate");
          if (state.cbBluetooth.state === $.NSControlStateValueOn) selected.push("bluetooth");
          if (state.cbCapsLock.state === $.NSControlStateValueOn) selected.push("capslock");
          if (state.cbDaemons.state === $.NSControlStateValueOn) selected.push("daemons");
          if (selected.length === 0) {
            showAlert("Nada seleccionado", "Marca al menos una optimización de Fase 2.", true);
            return;
          }
          var msg = "Se aplicarán las optimizaciones marcadas (" + selected.join(", ") + ") en tu instalación actual de macOS.";
          if (!confirmAction("Aplicar Post-Instalación (Fase 2)", msg, "Aplicar")) return;

          var out = execHelper(["apply-postinstall", selected.join(",")], true, "Aplicando post-instalación (" + selected.length + " módulos)...");
          if (out !== null) {
            showAlert("Post-Instalación Lista", "Las optimizaciones se aplicaron correctamente. Reinicia macOS para activar HiDPI y los nuevos ajustes.", false);
            refreshSystemAndDisks(false);
          }
        }
      },
      "runInstallEfi:": {
        types: ["void", ["id"]],
        implementation: function () {
          if (state.allDisks.length === 0) {
            showAlert("Sin particiones EFI", "No se detectaron particiones EFI. Pulsa 'Refrescar'.", true);
            return;
          }
          var diskIdx = state.popSsdDisk.indexOfSelectedItem;
          var disk = state.allDisks[diskIdx];
          var profileKeys = ["normal", "battery", "install", "vesa"];
          var profIdx = state.popProfile.indexOfSelectedItem;
          var profileKey = profileKeys[profIdx] || "normal";
          var profileTitle = ObjC.unwrap(state.popProfile.titleOfSelectedItem);
          var preserve = state.cbPreserveSmbios.state === $.NSControlStateValueOn ? "1" : "0";

          var msg =
            "Destino:\n  " + disk.label + "\n\n" +
            "Perfil a instalar:\n  " + profileTitle + "\n\n" +
            "Seguridad garantizada:\n" +
            "• EFI/Microsoft (Windows 10/11) NO se toca.\n" +
            "• Tu EFI/OC previo se guarda como copia de respaldo.\n" +
            "• Se valida plutil y SHA-256 de WhateverXe.kext.";
          if (!confirmAction("Instalar / Actualizar EFI", msg, "Instalar EFI")) return;

          var out = execHelper(["install-efi", disk.dev, profileKey, preserve], true, "Instalando EFI (" + profileKey + ") en " + disk.dev + "...");
          if (out !== null) {
            showAlert("¡EFI Instalado!", "OpenCore 1.0.8 + WhateverXe 0.9.0 instalado y verificado en /dev/" + disk.dev + ".\n\nReinicia para aplicar el nuevo perfil.", false);
            refreshSystemAndDisks(false);
          }
        }
      },
      "runDiagnostics:": {
        types: ["void", ["id"]],
        implementation: function () {
          execHelper(["diagnostics"], false, "Ejecutando diagnóstico del sistema...");
        }
      },
      "copyLog:": {
        types: ["void", ["id"]],
        implementation: function () {
          var pb = $.NSPasteboard.generalPasteboard;
          pb.clearContents;
          pb.setStringForType(state.txtLog.string, $.NSPasteboardTypeString);
          setBusy(false, "Registro copiado al portapapeles");
        }
      },
      "clearLog:": {
        types: ["void", ["id"]],
        implementation: function () {
          state.txtLog.string = $("");
        }
      }
    }
  });

  var ctrl = $.T14GuiController.alloc.init;

  // Menú estándar de macOS (Cmd+Q, Cmd+C, Cmd+A)
  var mainMenu = $.NSMenu.alloc.init;
  var appMenuItem = $.NSMenuItem.alloc.init;
  mainMenu.addItem(appMenuItem);
  var appMenu = $.NSMenu.alloc.init;
  appMenu.addItemWithTitleActionKeyEquivalent($("Salir del Instalador"), "terminate:", $("q"));
  appMenuItem.submenu = appMenu;

  var editMenuItem = $.NSMenuItem.alloc.init;
  mainMenu.addItem(editMenuItem);
  var editMenu = $.NSMenu.alloc.initWithTitle($("Edición"));
  editMenu.addItemWithTitleActionKeyEquivalent($("Copiar"), "copy:", $("c"));
  editMenu.addItemWithTitleActionKeyEquivalent($("Seleccionar todo"), "selectAll:", $("a"));
  editMenuItem.submenu = editMenu;
  app.mainMenu = mainMenu;

  // Ventana principal (760 x 670)
  var W = 760, H = 670;
  var style = $.NSWindowStyleMaskTitled | $.NSWindowStyleMaskClosable | $.NSWindowStyleMaskMiniaturizable;
  var win = $.NSWindow.alloc.initWithContentRectStyleMaskBackingDefer(
    makeRect(0, 0, W, H), style, $.NSBackingStoreBuffered, false
  );
  win.title = $("ThinkPad T14 Gen 2 Intel — Instalador Automático Hackintosh");
  win.delegate = ctrl;
  win.center;
  state.win = win;

  var root = win.contentView;

  // --------------------------------------------------------------------------
  //  ENCABEZADO + TARJETA DE ESTADO EN VIVO
  // --------------------------------------------------------------------------
  root.addSubview(makeLabel("ThinkPad T14 Gen 2 Intel — Instalador Hackintosh", 20, H - 38, 560, 24, 18, true, false));
  root.addSubview(makeLabel("macOS Sequoia 15.8.x  •  OpenCore 1.0.8  •  WhateverXe 0.9.0 (Audio HDMI + Hotplug)", 20, H - 58, 580, 18, 12, false, true));
  root.addSubview(makeButton("Refrescar", W - 120, H - 52, 100, 30, ctrl, "refreshAll:", false));

  var statusBox = $.NSBox.alloc.initWithFrame(makeRect(20, H - 142, W - 40, 76));
  statusBox.titlePosition = $.NSNoTitle;
  statusBox.boxType = $.NSBoxPrimary;
  state.lblSysInfo = makeLabel("Detectando hardware...", 12, 46, W - 70, 18, 12, true, false);
  state.lblHdmiInfo = makeLabel("Audio HDMI: comprobando...", 12, 26, W - 70, 17, 11.5, false, false);
  state.lblRec = makeLabel("", 12, 6, W - 70, 17, 11, false, true);
  statusBox.contentView.addSubview(state.lblSysInfo);
  statusBox.contentView.addSubview(state.lblHdmiInfo);
  statusBox.contentView.addSubview(state.lblRec);
  root.addSubview(statusBox);

  // --------------------------------------------------------------------------
  //  PESTAÑAS PRINCIPALES (NSTabView)
  // --------------------------------------------------------------------------
  var tabY = 235, tabH = H - 142 - tabY - 12; // ~281 px
  var tabView = $.NSTabView.alloc.initWithFrame(makeRect(20, tabY, W - 40, tabH));
  state.tabView = tabView;
  var innerW = W - 68;

  // --- TAB 1: PRIMERA INSTALACIÓN (USB) ---
  var tab1Item = $.NSTabViewItem.alloc.initWithIdentifier($("usb"));
  tab1Item.label = $("1. USB Instalación");
  var v1 = tab1Item.view;
  v1.addSubview(makeLabel("Preparar memoria USB para instalar macOS desde cero (Fase 1)", 14, 212, innerW, 20, 13.5, true, false));
  v1.addSubview(makeLabel(
    "La primera instalación usa config-install.plist (VESA + verbose) porque macOS recién instalado aún no tiene\n" +
    "WhateverXe-Graphics. Este asistente deja el perfil acelerado guardado en el USB listo para Fase 2.",
    14, 172, innerW, 36, 11.5, false, true
  ));
  v1.addSubview(makeLabel("Partición USB destino (solo discos externos por seguridad):", 14, 144, innerW, 18, 12, true, false));
  state.popUsb = makePopup(14, 112, innerW - 10, 28);
  v1.addSubview(state.popUsb);
  state.cbUsbSmbios = makeCheckbox("Generar SMBIOS único automáticamente (MacBookPro16,2) para todos los perfiles", 14, 78, innerW - 10, 22, true);
  v1.addSubview(state.cbUsbSmbios);
  v1.addSubview(makeButton("Preparar USB de Primera Instalación (config-install.plist)", 14, 24, 380, 34, ctrl, "runPrepareUsb:", false));
  tabView.addTabViewItem(tab1Item);

  // --- TAB 2: POST-INSTALACIÓN (FASE 1 + FASE 2) ---
  var tab2Item = $.NSTabViewItem.alloc.initWithIdentifier($("post"));
  tab2Item.label = $("2. Post-Instalación");
  var v2 = tab2Item.view;

  var boxP1 = $.NSBox.alloc.initWithFrame(makeRect(10, 148, innerW - 4, 88));
  boxP1.title = $("Fase 1 — Solo la primera vez tras instalar macOS (antes de tener aceleración Metal)");
  boxP1.contentView.addSubview(makeButton("1) Instalar WhateverXe-Graphics 0.4.6", 10, 34, 260, 28, ctrl, "runWexGfx:", false));
  state.popPhase1Disk = makePopup(282, 34, innerW - 306, 26);
  boxP1.contentView.addSubview(state.popPhase1Disk);
  boxP1.contentView.addSubview(makeButton("2) Activar EFI Acelerado + Audio HDMI en disco seleccionado", 10, 4, 390, 26, ctrl, "runPhase1Switch:", false));
  v2.addSubview(boxP1);

  var boxP2 = $.NSBox.alloc.initWithFrame(makeRect(10, 10, innerW - 4, 132));
  boxP2.title = $("Fase 2 — Optimizaciones de macOS (con Iris Xe / Metal ya activo)");
  state.cbHidpi = makeCheckbox("HiDPI 1080p autodetectado (DisplayResolutionEnabled)", 12, 82, 330, 20, true);
  state.cbPmset = makeCheckbox("S3 Sleep puro (pmset + limpiar sleepimage)", 350, 82, 320, 20, true);
  state.cbAntiUpdate = makeCheckbox("Bloquear descargas automáticas de macOS (anti-Tahoe)", 12, 58, 330, 20, true);
  state.cbBluetooth = makeCheckbox("Fix NVRAM Bluetooth (Intel AX201)", 350, 58, 320, 20, true);
  state.cbCapsLock = makeCheckbox("Bloq Mayús sin retraso (LaunchAgent)", 12, 34, 330, 20, true);
  state.cbDaemons = makeCheckbox("Ventilador t14fan + Teclado t14kbl (requiere CLT)", 350, 34, 320, 20, true);
  boxP2.contentView.addSubview(state.cbHidpi);
  boxP2.contentView.addSubview(state.cbPmset);
  boxP2.contentView.addSubview(state.cbAntiUpdate);
  boxP2.contentView.addSubview(state.cbBluetooth);
  boxP2.contentView.addSubview(state.cbCapsLock);
  boxP2.contentView.addSubview(state.cbDaemons);
  boxP2.contentView.addSubview(makeButton("Aplicar Post-Instalación Seleccionada", 12, 4, 280, 26, ctrl, "runPostInstall:", false));
  v2.addSubview(boxP2);
  tabView.addTabViewItem(tab2Item);

  // --- TAB 3: SSD INTERNO Y PERFILES ---
  var tab3Item = $.NSTabViewItem.alloc.initWithIdentifier($("ssd"));
  tab3Item.label = $("3. SSD y Perfiles");
  var v3 = tab3Item.view;
  v3.addSubview(makeLabel("Instalar EFI definitivo en el SSD interno o cambiar de perfil OpenCore", 14, 212, innerW, 20, 13.5, true, false));
  v3.addSubview(makeLabel(
    "Protege Windows 10/11 (nunca borra EFI/Microsoft), respalda tu EFI/OC anterior y verifica SHA-256 de WhateverXe.",
    14, 188, innerW, 18, 11.5, false, true
  ));
  v3.addSubview(makeLabel("Partición EFI destino (SSD interno o USB):", 14, 160, innerW, 18, 12, true, false));
  state.popSsdDisk = makePopup(14, 130, innerW - 10, 28);
  v3.addSubview(state.popSsdDisk);

  v3.addSubview(makeLabel("Perfil OpenCore a activar:", 14, 102, innerW, 18, 12, true, false));
  state.popProfile = makePopup(14, 72, innerW - 10, 28);
  state.popProfile.addItemWithTitle($("Normal — Iris Xe + Audio HDMI + Hotplug (Recomendado)"));
  state.popProfile.addItemWithTitle($("Máxima Batería — Wi-Fi PowerSave + Audio HDMI"));
  state.popProfile.addItemWithTitle($("Primera Instalación — VESA + Verbose (config-install.plist)"));
  state.popProfile.addItemWithTitle($("Rescate VESA — Modo Seguro (config-safe-vesa.plist)"));
  v3.addSubview(state.popProfile);

  state.cbPreserveSmbios = makeCheckbox("Conservar mi SMBIOS actual del disco destino (recomendado para no perder sesiones)", 14, 46, innerW - 10, 20, true);
  v3.addSubview(state.cbPreserveSmbios);
  v3.addSubview(makeButton("Instalar / Actualizar EFI en Disco Seleccionado", 14, 10, 340, 32, ctrl, "runInstallEfi:", false));
  tabView.addTabViewItem(tab3Item);

  // --- TAB 4: DIAGNÓSTICO ---
  var tab4Item = $.NSTabViewItem.alloc.initWithIdentifier($("diag"));
  tab4Item.label = $("4. Diagnóstico");
  var v4 = tab4Item.view;
  v4.addSubview(makeLabel("Verificación completa en 1 clic (solo lectura, no requiere contraseña)", 14, 212, innerW, 20, 13.5, true, false));
  v4.addSubview(makeLabel(
    "Inspecciona versión de macOS, aceleración Metal / Iris Xe, estado del módulo nativo de Audio HDMI + Hotplug\n" +
    "(TGLHdmiDisBufReady, TGLHdmiHotplugLog, salida HDMI), GPU Hang Recovery, kexts cargados, ventilador y energía.",
    14, 170, innerW, 36, 11.5, false, true
  ));
  v4.addSubview(makeButton("Ejecutar Diagnóstico Completo", 14, 118, 250, 34, ctrl, "runDiagnostics:", false));
  v4.addSubview(makeButton("Copiar Registro al Portapapeles", 278, 118, 250, 34, ctrl, "copyLog:", false));
  v4.addSubview(makeLabel(
    "Consejo: si abres un Issue o quieres guardar un respaldo del estado de tu equipo, ejecuta el diagnóstico\n" +
    "y pulsa 'Copiar Registro al Portapapeles'.",
    14, 68, innerW, 36, 11.5, false, true
  ));
  tabView.addTabViewItem(tab4Item);

  root.addSubview(tabView);

  // --------------------------------------------------------------------------
  //  CONSOLA DE REGISTRO EN VIVO (INFERIOR)
  // --------------------------------------------------------------------------
  root.addSubview(makeLabel("Registro de actividad", 20, 206, 180, 18, 12, true, false));
  state.spinner = $.NSProgressIndicator.alloc.initWithFrame(makeRect(168, 206, 16, 16));
  state.spinner.style = $.NSProgressIndicatorStyleSpinning;
  state.spinner.controlSize = $.NSControlSizeSmall;
  state.spinner.hidden = true;
  root.addSubview(state.spinner);

  state.lblProgress = makeLabel("Listo", 190, 206, 360, 18, 11.5, false, true);
  root.addSubview(state.lblProgress);

  root.addSubview(makeButton("Copiar", W - 180, 202, 74, 24, ctrl, "copyLog:", false));
  root.addSubview(makeButton("Limpiar", W - 98, 202, 78, 24, ctrl, "clearLog:", false));

  var scroll = $.NSScrollView.alloc.initWithFrame(makeRect(20, 18, W - 40, 180));
  scroll.hasVerticalScroller = true;
  scroll.borderType = $.NSBezelBorder;
  var txtLog = $.NSTextView.alloc.initWithFrame(makeRect(0, 0, W - 56, 180));
  txtLog.editable = false;
  txtLog.selectable = true;
  txtLog.font = $.NSFont.fontWithNameSize($("Menlo"), 11);
  txtLog.autoresizingMask = $.NSViewWidthSizable;
  scroll.documentView = txtLog;
  root.addSubview(scroll);
  state.txtLog = txtLog;

  // Mostrar ventana y cargar estado inicial
  win.makeKeyAndOrderFront(null);
  app.activateIgnoringOtherApps(true);

  appendLog("ThinkPad T14 Gen 2 Intel — Instalador Gráfico listo.");
  appendLog("Carpeta del paquete: " + rootDir);
  refreshSystemAndDisks(true);

  if (smokeTest) {
    flushUI();
    var summary =
      "GUI_SMOKE_TEST_OK | usb=" + state.usbDisks.length +
      " | all=" + state.allDisks.length +
      " | sys=" + ObjC.unwrap(state.lblSysInfo.stringValue) +
      " | hdmi=" + ObjC.unwrap(state.lblHdmiInfo.stringValue);
    win.delegate = null;
    win.close;
    return summary;
  }

  app.run;
}
