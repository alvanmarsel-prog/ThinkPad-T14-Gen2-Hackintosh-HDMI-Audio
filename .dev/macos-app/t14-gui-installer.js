// ============================================================================
//  ThinkPad T14 Gen 2 Intel — Instalador Gráfico Nativo (macOS Cocoa / JXA)
//  Modo Automático de 1 solo clic (autodetección de Fase 1 / Fase 2 / Todo OK)
//  + botón inferior para abrir el Modo Manual / Avanzado completo.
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
  tf.font = isBold
    ? $.NSFont.boldSystemFontOfSize(fontSize)
    : $.NSFont.systemFontOfSize(fontSize);
  tf.textColor = secondary ? $.NSColor.secondaryLabelColor : $.NSColor.labelColor;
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
  return $.NSPopUpButton.alloc.initWithFramePullsDown(makeRect(x, y, w, h), false);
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
  if (!rootDir) {
    rootDir = ObjC.unwrap(fm.currentDirectoryPath);
  }
  var helperPath = rootDir + "/t14-gui-helper.sh";
  if (!fm.fileExistsAtPath($(helperPath))) {
    helperPath = rootDir + "/tools/t14-gui-helper.sh";
  }

  var app = $.NSApplication.sharedApplication;
  app.setActivationPolicy($.NSApplicationActivationPolicyRegular);
  var iconPath = rootDir + "/AppIcon.icns";
  if (fm.fileExistsAtPath($(iconPath))) {
    var iconImg = $.NSImage.alloc.initWithContentsOfFile($(iconPath));
    if (iconImg) app.applicationIconImage = iconImg;
  }

  var currentApp = Application.currentApplication();
  currentApp.includeStandardAdditions = true;

  var state = {
    usbDisks: [],
    allDisks: [],
    detect: {},
    busy: false,
    manualMode: false,
    // Ventana y vistas principales
    win: null,
    autoView: null,
    manualView: null,
    tabView: null,
    // Controles del Modo Automático
    lblSysMeta: null,
    lblPhaseTitle: null,
    lblPhaseDesc: null,
    chkLabels: {},
    btnAutoAction: null,
    // Controles del Modo Manual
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
    // Consola inferior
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
    state.txtLog.string = $(cur + text);
    state.txtLog.font = $.NSFont.fontWithNameSize($("Menlo"), 11);
    state.txtLog.textColor = $.NSColor.labelColor;
    state.txtLog.scrollRangeToVisible($.NSMakeRange(state.txtLog.string.length, 0));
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

  function badge(ok, text) {
    return (ok ? "✅  " : "⏳  ") + text;
  }

  function refreshAllState() {
    setBusy(true, "Detectando fase, hardware y discos...");
    var kv = {};
    try {
      var raw = currentApp.doShellScript("/bin/zsh " + shQuote(helperPath) + " auto-detect 2>&1");
      raw.split(/\r\n|\r|\n/).forEach(function (l) {
        var idx = l.indexOf("=");
        if (idx > 0) kv[l.slice(0, idx)] = l.slice(idx + 1);
      });
    } catch (e) {
      appendLog("[AVISO] Error al detectar estado: " + e);
    }
    state.detect = kv;

    // Actualizar tarjeta principal del Modo Automático
    state.lblSysMeta.stringValue = $(
      "macOS " + (kv.OS_VER || "?") + "  •  SMBIOS: " + (kv.MODEL || "?") + "  •  Audio HDMI: " + (kv.HDMI_TEXT || "?")
    );
    state.lblPhaseTitle.stringValue = $(kv.PHASE_TITLE || "Analizando estado del sistema...");
    state.lblPhaseDesc.stringValue = $(kv.PHASE_DESC || "");
    state.btnAutoAction.title = $(kv.BUTTON_LABEL || "▶ Iniciar Configuración Automática");

    if (kv.PHASE === "READY") {
      state.lblPhaseTitle.textColor = $.NSColor.systemGreenColor;
    } else if (kv.PHASE === "PHASE1") {
      state.lblPhaseTitle.textColor = $.NSColor.systemOrangeColor;
    } else {
      state.lblPhaseTitle.textColor = $.NSColor.systemBlueColor;
    }

    // Actualizar checklist visual
    state.chkLabels.accel.stringValue = $(badge(kv.CHK_ACCEL === "1", "Aceleración Metal / Intel Iris Xe"));
    state.chkLabels.hdmi.stringValue = $(badge(kv.CHK_HDMI === "1", "Audio HDMI + Hotplug (-wex-tgl-hdmi-audio)"));
    state.chkLabels.hidpi.stringValue = $(badge(kv.CHK_HIDPI === "1", "Pantalla HiDPI 1080p"));
    state.chkLabels.pmset.stringValue = $(badge(kv.CHK_PMSET === "1", "Energía S3 Sleep puro (pmset)"));
    state.chkLabels.antiupd.stringValue = $(badge(kv.CHK_ANTIUPD === "1", "Bloqueo anti-actualizaciones (anti-Tahoe)"));
    state.chkLabels.bt.stringValue = $(badge(kv.CHK_BT === "1", "Fix NVRAM Bluetooth (Intel AX201)"));
    state.chkLabels.caps.stringValue = $(badge(kv.CHK_CAPS === "1", "Bloq Mayús sin retraso"));
    state.chkLabels.daemons.stringValue = $(badge(kv.CHK_DAEMONS === "1", "Ventilador t14fan + Teclado t14kbl"));

    var ssdDev = kv.INTERNAL_EFI ? "/dev/" + kv.INTERNAL_EFI : "SSD interno";
    state.chkLabels.ssd.stringValue = $(
      badge(kv.CHK_SSD === "1", "EFI definitivo con Audio HDMI en " + ssdDev + " (Windows 100% protegido)")
    );

    // Actualizar listas de discos para Modo Manual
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

  function setManualMode(enabled) {
    state.manualMode = enabled;
    state.autoView.hidden = enabled;
    state.manualView.hidden = !enabled;
  }

  ObjC.registerSubclass({
    name: "T14AutoGuiController",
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
          appendLog("── Actualizando autodetección de fase y discos ──");
          refreshAllState();
        }
      },
      "showManualMode:": {
        types: ["void", ["id"]],
        implementation: function () {
          setManualMode(true);
        }
      },
      "showAutoMode:": {
        types: ["void", ["id"]],
        implementation: function () {
          setManualMode(false);
          refreshAllState();
        }
      },
      "runAutoPhase:": {
        types: ["void", ["id"]],
        implementation: function () {
          var kv = state.detect || {};
          var phase = kv.PHASE || "READY";

          if (phase === "PHASE1") {
            var msg1 =
              "Se ejecutará la FASE 1 automática:\n\n" +
              "1. Descargar e instalar WhateverXe-Graphics 0.4.6 (Metal / OpenGL).\n" +
              "2. Activar automáticamente el EFI acelerado con Audio HDMI + Hotplug conservando tu SMBIOS.\n\n" +
              "Al terminar deberás APAGAR y volver a encender el ThinkPad.";
            if (!confirmAction("Iniciar Fase 1 Automática", msg1, "Iniciar Fase 1")) return;

            var out1 = execHelper(["auto-phase1"], true, "Ejecutando Fase 1 automática (gráficos + EFI acelerado)...");
            if (out1 !== null) {
              showAlert(
                "¡Fase 1 Completada!",
                "Ahora APAGA el ThinkPad por completo (Menú Apple → Apagar) y vuelve a encenderlo.\n\n" +
                "Al entrar con aceleración Metal, abre de nuevo 'ThinkPad T14 Gen 2 Installer' y pulsa 'Iniciar Fase 2 Automática'.",
                false
              );
              refreshAllState();
            }
          } else if (phase === "PHASE2") {
            var pend = kv.PENDING_TEXT || "ajustes pendientes";
            var msg2 =
              "Se instalará automáticamente TODO lo que falta en tu ThinkPad:\n\n" +
              "• " + pend.split(", ").join("\n• ") + "\n\n" +
              "Seguridad: tu partición de Windows (EFI/Microsoft) y tu SMBIOS personal serán 100% preservados.";
            if (!confirmAction("Iniciar Fase 2 Automática", msg2, "Instalar Todo Ahora")) return;

            var out2 = execHelper(["auto-phase2"], true, "Ejecutando Fase 2 automática (optimizaciones + SSD interno)...");
            if (out2 !== null) {
              showAlert(
                "¡Fase 2 Completada!",
                "Tu ThinkPad T14 Gen 2 quedó configurada al 100%.\n\n" +
                "Ya puedes desconectar el USB y reiniciar directo desde el SSD interno.",
                false
              );
              refreshAllState();
            }
          } else {
            execHelper(["diagnostics"], false, "Todo está al día — ejecutando diagnóstico de verificación...");
          }
        }
      },
      // Acciones del Modo Manual / Avanzado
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
            refreshAllState();
          }
        }
      },
      "runWexGfx:": {
        types: ["void", ["id"]],
        implementation: function () {
          var msg =
            "Descargará (si no existe localmente) e instalará WhateverXe-Graphics-0.4.6.pkg en macOS.";
          if (!confirmAction("Instalar Drivers Gráficos (Fase 1)", msg, "Instalar Drivers")) return;
          var out = execHelper(["install-wex-graphics"], true, "Instalando WhateverXe-Graphics-0.4.6.pkg...");
          if (out !== null) {
            showAlert("Drivers Instalados", "Ahora activa el EFI Acelerado y APAGA por completo antes de encender.", false);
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
          var msg = "Se activará el perfil acelerado (Iris Xe + Audio HDMI + Hotplug) en:\n\n  " + disk.label;
          if (!confirmAction("Activar EFI Acelerado + Audio HDMI", msg, "Activar EFI")) return;
          var out = execHelper(["install-efi", disk.dev, "normal", "1"], true, "Activando EFI acelerado en " + disk.dev + "...");
          if (out !== null) {
            showAlert("EFI Acelerado Activado", "APAGA el ThinkPad por completo y vuelve a encender.", false);
            refreshAllState();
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
            showAlert("Nada seleccionado", "Marca al menos una optimización.", true);
            return;
          }
          if (!confirmAction("Aplicar Post-Instalación Manual", "Se aplicarán: " + selected.join(", "), "Aplicar")) return;
          var out = execHelper(["apply-postinstall", selected.join(",")], true, "Aplicando post-instalación (" + selected.length + " módulos)...");
          if (out !== null) {
            showAlert("Post-Instalación Lista", "Optimizaciones aplicadas correctamente.", false);
            refreshAllState();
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
            "Perfil:\n  " + profileTitle + "\n\n" +
            "• EFI/Microsoft (Windows) NO se toca.\n" +
            "• Se respalda EFI/OC previo y se valida SHA-256.";
          if (!confirmAction("Instalar / Actualizar EFI", msg, "Instalar EFI")) return;
          var out = execHelper(["install-efi", disk.dev, profileKey, preserve], true, "Instalando EFI (" + profileKey + ") en " + disk.dev + "...");
          if (out !== null) {
            showAlert("¡EFI Instalado!", "OpenCore 1.0.8 + WhateverXe 0.9.0 instalado y verificado en /dev/" + disk.dev + ".", false);
            refreshAllState();
          }
        }
      },
      "runDiagnostics:": {
        types: ["void", ["id"]],
        implementation: function () {
          execHelper(["diagnostics"], false, "Ejecutando diagnóstico completo del sistema...");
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

  var ctrl = $.T14AutoGuiController.alloc.init;

  // Menú estándar de macOS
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
  //  ENCABEZADO SUPERIOR
  // --------------------------------------------------------------------------
  root.addSubview(makeLabel("ThinkPad T14 Gen 2 Intel — Instalador Automático", 20, H - 38, 560, 24, 18, true, false));
  root.addSubview(makeLabel("macOS Sequoia 15.8.x  •  OpenCore 1.0.8  •  WhateverXe 0.9.0 (Audio HDMI + Hotplug)", 20, H - 58, 590, 18, 12, false, true));
  root.addSubview(makeButton("Refrescar", W - 120, H - 52, 100, 30, ctrl, "refreshAll:", false));

  var bodyY = 232, bodyH = H - 68 - bodyY; // 370 px

  // ==========================================================================
  //  VISTA 1: MODO AUTOMÁTICO (1 SOLO CLIC — PANTALLA POR DEFECTO)
  // ==========================================================================
  var autoView = $.NSView.alloc.initWithFrame(makeRect(20, bodyY, W - 40, bodyH));
  var AW = W - 40; // 720 px

  // Tarjeta de fase detectada
  var phaseBox = $.NSBox.alloc.initWithFrame(makeRect(0, bodyH - 102, AW, 98));
  phaseBox.titlePosition = $.NSNoTitle;
  phaseBox.boxType = $.NSBoxPrimary;
  state.lblSysMeta = makeLabel("Detectando hardware...", 14, 70, AW - 28, 17, 11.5, false, true);
  state.lblPhaseTitle = makeLabel("Analizando fase actual...", 14, 44, AW - 28, 22, 15, true, false);
  state.lblPhaseDesc = makeLabel("", 14, 8, AW - 28, 34, 11.5, false, false);
  phaseBox.contentView.addSubview(state.lblSysMeta);
  phaseBox.contentView.addSubview(state.lblPhaseTitle);
  phaseBox.contentView.addSubview(state.lblPhaseDesc);
  autoView.addSubview(phaseBox);

  // Tarjeta de checklist autodetectado
  var listBox = $.NSBox.alloc.initWithFrame(makeRect(0, 104, AW, 156));
  listBox.title = $("Estado detectado automáticamente en este equipo");
  var col1X = 14, col2X = 360;
  state.chkLabels.accel   = makeLabel("⏳  Aceleración Metal / Intel Iris Xe", col1X, 104, 336, 18, 12, false, false);
  state.chkLabels.hdmi    = makeLabel("⏳  Audio HDMI + Hotplug", col2X, 104, 344, 18, 12, false, false);
  state.chkLabels.hidpi   = makeLabel("⏳  Pantalla HiDPI 1080p", col1X, 80, 336, 18, 12, false, false);
  state.chkLabels.pmset   = makeLabel("⏳  Energía S3 Sleep puro", col2X, 80, 344, 18, 12, false, false);
  state.chkLabels.antiupd = makeLabel("⏳  Bloqueo anti-Tahoe", col1X, 56, 336, 18, 12, false, false);
  state.chkLabels.bt      = makeLabel("⏳  Fix Bluetooth AX201", col2X, 56, 344, 18, 12, false, false);
  state.chkLabels.caps    = makeLabel("⏳  Bloq Mayús sin retraso", col1X, 32, 336, 18, 12, false, false);
  state.chkLabels.daemons = makeLabel("⏳  Ventilador t14fan + Teclado t14kbl", col2X, 32, 344, 18, 12, false, false);
  state.chkLabels.ssd     = makeLabel("⏳  EFI definitivo en SSD interno", col1X, 8, AW - 28, 18, 12, true, false);
  listBox.contentView.addSubview(state.chkLabels.accel);
  listBox.contentView.addSubview(state.chkLabels.hdmi);
  listBox.contentView.addSubview(state.chkLabels.hidpi);
  listBox.contentView.addSubview(state.chkLabels.pmset);
  listBox.contentView.addSubview(state.chkLabels.antiupd);
  listBox.contentView.addSubview(state.chkLabels.bt);
  listBox.contentView.addSubview(state.chkLabels.caps);
  listBox.contentView.addSubview(state.chkLabels.daemons);
  listBox.contentView.addSubview(state.chkLabels.ssd);
  autoView.addSubview(listBox);

  // Botón grande principal de 1 solo clic
  state.btnAutoAction = makeButton("▶ Iniciar Configuración Automática", 0, 50, AW, 42, ctrl, "runAutoPhase:", true);
  state.btnAutoAction.font = $.NSFont.boldSystemFontOfSize(14);
  autoView.addSubview(state.btnAutoAction);

  // Barra inferior para cambiar a Modo Manual / Avanzado
  autoView.addSubview(makeLabel("¿Prefieres elegir manualmente cada opción, crear un USB o cambiar de perfil?", 2, 12, 490, 18, 11.5, false, true));
  autoView.addSubview(makeButton("⚙ Modo Manual / Avanzado", AW - 210, 6, 210, 30, ctrl, "showManualMode:", false));

  state.autoView = autoView;
  root.addSubview(autoView);

  // ==========================================================================
  //  VISTA 2: MODO MANUAL / AVANZADO (4 PESTAÑAS COMPLETAS)
  // ==========================================================================
  var manualView = $.NSView.alloc.initWithFrame(makeRect(20, bodyY, AW, bodyH));
  manualView.hidden = true;

  manualView.addSubview(makeButton("← Volver al Modo Automático (1 clic)", 0, bodyH - 32, 260, 28, ctrl, "showAutoMode:", false));
  manualView.addSubview(makeLabel("Modo Manual / Avanzado — Control total paso a paso", 274, bodyH - 28, 430, 20, 12.5, true, true));

  var tabView = $.NSTabView.alloc.initWithFrame(makeRect(0, 4, AW, bodyH - 42));
  state.tabView = tabView;
  var innerW = AW - 28;

  // --- TAB 1: USB PRIMERA INSTALACIÓN ---
  var tab1Item = $.NSTabViewItem.alloc.initWithIdentifier($("usb"));
  tab1Item.label = $("1. USB Instalación");
  var v1 = tab1Item.view;
  v1.addSubview(makeLabel("Preparar memoria USB para instalar macOS desde cero (config-install.plist)", 14, 246, innerW, 20, 13.5, true, false));
  v1.addSubview(makeLabel(
    "Instala OpenCore 1.0.8 con config-install.plist (VESA + verbose) y guarda config-acelerado.plist para Fase 2.",
    14, 220, innerW, 20, 11.5, false, true
  ));
  v1.addSubview(makeLabel("Partición USB destino (solo discos externos por seguridad):", 14, 184, innerW, 18, 12, true, false));
  state.popUsb = makePopup(14, 152, innerW - 10, 28);
  v1.addSubview(state.popUsb);
  state.cbUsbSmbios = makeCheckbox("Generar SMBIOS único automáticamente (MacBookPro16,2) para todos los perfiles", 14, 114, innerW - 10, 22, true);
  v1.addSubview(state.cbUsbSmbios);
  v1.addSubview(makeButton("Preparar USB de Primera Instalación", 14, 54, 340, 34, ctrl, "runPrepareUsb:", false));
  tabView.addTabViewItem(tab1Item);

  // --- TAB 2: POST-INSTALACIÓN MANUAL ---
  var tab2Item = $.NSTabViewItem.alloc.initWithIdentifier($("post"));
  tab2Item.label = $("2. Post-Instalación");
  var v2 = tab2Item.view;

  var boxP1 = $.NSBox.alloc.initWithFrame(makeRect(10, 174, innerW - 4, 96));
  boxP1.title = $("Fase 1 — Solo antes de tener aceleración Metal");
  boxP1.contentView.addSubview(makeButton("1) Instalar WhateverXe-Graphics 0.4.6", 10, 40, 260, 28, ctrl, "runWexGfx:", false));
  state.popPhase1Disk = makePopup(282, 40, innerW - 306, 26);
  boxP1.contentView.addSubview(state.popPhase1Disk);
  boxP1.contentView.addSubview(makeButton("2) Activar EFI Acelerado + Audio HDMI en disco seleccionado", 10, 8, 390, 26, ctrl, "runPhase1Switch:", false));
  v2.addSubview(boxP1);

  var boxP2 = $.NSBox.alloc.initWithFrame(makeRect(10, 14, innerW - 4, 152));
  boxP2.title = $("Fase 2 — Elegir optimizaciones manualmente");
  state.cbHidpi = makeCheckbox("HiDPI 1080p autodetectado (DisplayResolutionEnabled)", 12, 98, 330, 20, true);
  state.cbPmset = makeCheckbox("S3 Sleep puro (pmset + limpiar sleepimage)", 350, 98, 320, 20, true);
  state.cbAntiUpdate = makeCheckbox("Bloquear descargas automáticas de macOS (anti-Tahoe)", 12, 72, 330, 20, true);
  state.cbBluetooth = makeCheckbox("Fix NVRAM Bluetooth (Intel AX201)", 350, 72, 320, 20, true);
  state.cbCapsLock = makeCheckbox("Bloq Mayús sin retraso (LaunchAgent)", 12, 46, 330, 20, true);
  state.cbDaemons = makeCheckbox("Ventilador t14fan + Teclado t14kbl (requiere CLT)", 350, 46, 320, 20, true);
  boxP2.contentView.addSubview(state.cbHidpi);
  boxP2.contentView.addSubview(state.cbPmset);
  boxP2.contentView.addSubview(state.cbAntiUpdate);
  boxP2.contentView.addSubview(state.cbBluetooth);
  boxP2.contentView.addSubview(state.cbCapsLock);
  boxP2.contentView.addSubview(state.cbDaemons);
  boxP2.contentView.addSubview(makeButton("Aplicar Post-Instalación Seleccionada", 12, 10, 290, 28, ctrl, "runPostInstall:", false));
  v2.addSubview(boxP2);
  tabView.addTabViewItem(tab2Item);

  // --- TAB 3: SSD INTERNO Y PERFILES ---
  var tab3Item = $.NSTabViewItem.alloc.initWithIdentifier($("ssd"));
  tab3Item.label = $("3. SSD y Perfiles");
  var v3 = tab3Item.view;
  v3.addSubview(makeLabel("Instalar EFI definitivo en SSD interno o cambiar de perfil OpenCore", 14, 246, innerW, 20, 13.5, true, false));
  v3.addSubview(makeLabel("Protege Windows (EFI/Microsoft), respalda EFI/OC previo y valida SHA-256 de WhateverXe.", 14, 222, innerW, 18, 11.5, false, true));
  v3.addSubview(makeLabel("Partición EFI destino (SSD interno o USB):", 14, 190, innerW, 18, 12, true, false));
  state.popSsdDisk = makePopup(14, 160, innerW - 10, 28);
  v3.addSubview(state.popSsdDisk);

  v3.addSubview(makeLabel("Perfil OpenCore a activar:", 14, 128, innerW, 18, 12, true, false));
  state.popProfile = makePopup(14, 98, innerW - 10, 28);
  state.popProfile.addItemWithTitle($("Normal — Iris Xe + Audio HDMI + Hotplug (Recomendado)"));
  state.popProfile.addItemWithTitle($("Máxima Batería — Wi-Fi PowerSave + Audio HDMI"));
  state.popProfile.addItemWithTitle($("Primera Instalación — VESA + Verbose (config-install.plist)"));
  state.popProfile.addItemWithTitle($("Rescate VESA — Modo Seguro (config-safe-vesa.plist)"));
  v3.addSubview(state.popProfile);

  state.cbPreserveSmbios = makeCheckbox("Conservar mi SMBIOS actual del disco destino (recomendado)", 14, 64, innerW - 10, 20, true);
  v3.addSubview(state.cbPreserveSmbios);
  v3.addSubview(makeButton("Instalar / Actualizar EFI en Disco Seleccionado", 14, 20, 340, 32, ctrl, "runInstallEfi:", false));
  tabView.addTabViewItem(tab3Item);

  // --- TAB 4: DIAGNÓSTICO ---
  var tab4Item = $.NSTabViewItem.alloc.initWithIdentifier($("diag"));
  tab4Item.label = $("4. Diagnóstico");
  var v4 = tab4Item.view;
  v4.addSubview(makeLabel("Verificación completa en 1 clic (solo lectura, no requiere contraseña)", 14, 246, innerW, 20, 13.5, true, false));
  v4.addSubview(makeLabel(
    "Comprueba Metal / Iris Xe, Audio HDMI + Hotplug (TGLHdmiDisBufReady, TGLHdmiHotplugLog),\n" +
    "GPU Hang Recovery, kexts cargados, ventilador t14fan, teclado t14kbl y energía pmset.",
    14, 202, innerW, 38, 11.5, false, true
  ));
  v4.addSubview(makeButton("Ejecutar Diagnóstico Completo", 14, 144, 250, 34, ctrl, "runDiagnostics:", false));
  v4.addSubview(makeButton("Copiar Registro al Portapapeles", 278, 144, 250, 34, ctrl, "copyLog:", false));
  tabView.addTabViewItem(tab4Item);

  manualView.addSubview(tabView);
  state.manualView = manualView;
  root.addSubview(manualView);

  // --------------------------------------------------------------------------
  //  CONSOLA DE REGISTRO EN VIVO (INFERIOR)
  // --------------------------------------------------------------------------
  root.addSubview(makeLabel("Registro de actividad", 20, 204, 180, 18, 12, true, false));
  state.spinner = $.NSProgressIndicator.alloc.initWithFrame(makeRect(168, 204, 16, 16));
  state.spinner.style = $.NSProgressIndicatorStyleSpinning;
  state.spinner.controlSize = $.NSControlSizeSmall;
  state.spinner.hidden = true;
  root.addSubview(state.spinner);

  state.lblProgress = makeLabel("Listo", 190, 204, 360, 18, 11.5, false, true);
  root.addSubview(state.lblProgress);

  root.addSubview(makeButton("Copiar", W - 180, 200, 74, 24, ctrl, "copyLog:", false));
  root.addSubview(makeButton("Limpiar", W - 98, 200, 78, 24, ctrl, "clearLog:", false));

  var scroll = $.NSScrollView.alloc.initWithFrame(makeRect(20, 18, W - 40, 178));
  scroll.hasVerticalScroller = true;
  scroll.borderType = $.NSBezelBorder;
  var txtLog = $.NSTextView.alloc.initWithFrame(makeRect(0, 0, W - 56, 178));
  txtLog.editable = false;
  txtLog.selectable = true;
  txtLog.font = $.NSFont.fontWithNameSize($("Menlo"), 11);
  txtLog.autoresizingMask = $.NSViewWidthSizable;
  scroll.documentView = txtLog;
  root.addSubview(scroll);
  state.txtLog = txtLog;

  win.makeKeyAndOrderFront(null);
  app.activateIgnoringOtherApps(true);

  appendLog("ThinkPad T14 Gen 2 Intel — Instalador Automático listo.");
  appendLog("Carpeta del paquete: " + rootDir);
  refreshAllState();

  if (smokeTest) {
    flushUI();
    var summary =
      "GUI_AUTO_SMOKE_OK | phase=" + (state.detect.PHASE || "?") +
      " | pending=" + (state.detect.PENDING_COUNT || "0") +
      " | btn=" + ObjC.unwrap(state.btnAutoAction.title) +
      " | title=" + ObjC.unwrap(state.lblPhaseTitle.stringValue);
    win.delegate = null;
    win.close;
    return summary;
  }

  app.run;
}
