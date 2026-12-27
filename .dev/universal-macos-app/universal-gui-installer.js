// ============================================================================
//  Universal Hackintosh Installer v2.0 — App Nativa Cocoa (macOS Sequoia)
//  1-Click Automático + Asistente de Audio (layout-id) + Autoparche S3 + Auditoría
// ============================================================================
ObjC.import("Cocoa");
ObjC.import("Foundation");

function shQuote(str) { return "'" + String(str).replace(/'/g, "'\\''") + "'"; }
function R(x, y, w, h) { return $.NSMakeRect(x, y, w, h); }

function makeLabel(text, x, y, w, h, size, bold, secondary) {
  var tf = $.NSTextField.alloc.initWithFrame(R(x, y, w, h));
  tf.stringValue = $(text);
  tf.bezeled = false; tf.drawsBackground = false; tf.editable = false; tf.selectable = true;
  tf.lineBreakMode = $.NSLineBreakByWordWrapping;
  tf.font = bold ? $.NSFont.boldSystemFontOfSize(size) : $.NSFont.systemFontOfSize(size);
  tf.textColor = secondary ? $.NSColor.secondaryLabelColor : $.NSColor.labelColor;
  return tf;
}

function makeButton(title, x, y, w, h, target, action, primary) {
  var b = $.NSButton.alloc.initWithFrame(R(x, y, w, h));
  b.title = $(title);
  b.bezelStyle = $.NSBezelStyleRounded;
  b.target = target;
  b.action = action;
  if (primary) b.keyEquivalent = $("\r");
  return b;
}

function run(argv) {
  var smokeTest = false, rootDir = "";
  for (var i = 0; argv && i < argv.length; i++) {
    var v = String(argv[i]);
    if (v === "--smoke-test") smokeTest = true;
    else if (!rootDir) rootDir = v;
  }
  var fm = $.NSFileManager.defaultManager;
  if (!rootDir) rootDir = ObjC.unwrap(fm.currentDirectoryPath);
  var helper = rootDir + "/universal-gui-helper.sh";

  var app = $.NSApplication.sharedApplication;
  app.setActivationPolicy($.NSApplicationActivationPolicyRegular);
  if (fm.fileExistsAtPath($(rootDir + "/AppIcon.icns"))) {
    var ic = $.NSImage.alloc.initWithContentsOfFile($(rootDir + "/AppIcon.icns"));
    if (ic) app.applicationIconImage = ic;
  }

  var curApp = Application.currentApplication();
  curApp.includeStandardAdditions = true;
  var st = { busy: false, det: {}, labels: {} };

  function flush() { $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05)); }
  function appendLog(t) {
    if (!st.txtLog) return;
    var s = String(t).replace(/\r\n|\r/g, "\n");
    if (!s.endsWith("\n")) s += "\n";
    var cur = ObjC.unwrap(st.txtLog.string) || "";
    st.txtLog.string = $(cur + s);
    st.txtLog.font = $.NSFont.fontWithNameSize($("Menlo"), 11);
    st.txtLog.scrollRangeToVisible($.NSMakeRange(st.txtLog.string.length, 0));
    flush();
  }
  function alertBox(title, msg, warn) {
    var a = $.NSAlert.alloc.init;
    a.messageText = $(title); a.informativeText = $(msg);
    a.alertStyle = warn ? $.NSAlertStyleWarning : $.NSAlertStyleInformational;
    a.addButtonWithTitle($("Aceptar"));
    a.runModal;
  }
  function runHelper(args, admin, status) {
    if (st.busy) return null;
    st.busy = true;
    st.lblProgress.stringValue = $(status || "Ejecutando...");
    flush();
    var cmd = "/bin/zsh " + shQuote(helper);
    for (var i = 0; i < args.length; i++) cmd += " " + shQuote(args[i]);
    cmd += " 2>&1";
    appendLog("▶ " + (status || args.join(" ")));
    try {
      var out = admin ? curApp.doShellScript(cmd, { administratorPrivileges: true }) : curApp.doShellScript(cmd);
      if (out) appendLog(out);
      st.lblProgress.stringValue = $("Completado");
      st.busy = false; flush();
      return String(out || "");
    } catch (e) {
      var m = String(e && e.message ? e.message : e);
      appendLog(m.indexOf("-128") !== -1 ? "[CANCELADO]" : "[ERROR] " + m);
      st.lblProgress.stringValue = $("Error / Cancelado");
      st.busy = false; flush();
      if (m.indexOf("-128") === -1) alertBox("Error", m, true);
      return null;
    }
  }

  function badge(ok, txt) { return (ok ? "✅  " : "⏳  ") + txt; }

  function refresh() {
    var kv = {};
    try {
      var raw = curApp.doShellScript("/bin/zsh " + shQuote(helper) + " auto-detect 2>&1");
      raw.split(/\r\n|\r|\n/).forEach(function (l) {
        var p = l.indexOf("=");
        if (p > 0) kv[l.slice(0, p)] = l.slice(p + 1);
      });
    } catch (e) {}
    st.det = kv;
    st.lblMeta.stringValue = $("macOS " + (kv.OS_VER || "?") + "  •  " + (kv.MODEL || "?") + "  •  " + (kv.CPU_BRAND || ""));
    st.lblPhase.stringValue = $(kv.PHASE_TITLE || "Detectando estado...");
    st.lblDesc.stringValue = $(kv.PHASE_DESC || "");
    st.btnAuto.title = $(kv.BUTTON_LABEL || "▶ Iniciar Configuración Automática");
    st.labels.accel.stringValue = $(badge(kv.CHK_ACCEL === "1", "Aceleración gráfica Metal"));
    st.labels.audio.stringValue = $(badge(kv.CHK_AUDIO === "1", "Audio nativo (" + (kv.CODEC_NAME || "AppleALC") + ", layout=" + (kv.CUR_LAYOUT || "?") + ")"));
    st.labels.pmset.stringValue = $(badge(kv.CHK_PMSET === "1", "Suspensión S3 pura (pmset)"));
    st.labels.hidpi.stringValue = $(badge(kv.CHK_HIDPI === "1", "Escala HiDPI activada"));
    st.labels.antiupd.stringValue = $(badge(kv.CHK_ANTIUPD === "1", "Bloqueo anti-actualizaciones (anti-Tahoe)"));
    st.labels.tb4.stringValue = $(badge(kv.CHK_TB4 === "1", "Thunderbolt 4 / USB4 (OpenUSB4 — si aplica)"));
    st.labels.ssd.stringValue = $(badge(kv.CHK_SSD === "1", "EFI personalizado en /dev/" + (kv.INTERNAL_EFI || "disk0s1") + " (Windows protegido)"));
  }

  ObjC.registerSubclass({
    name: "UniversalCtrl",
    superclass: "NSObject",
    methods: {
      "onAutoRun:": {
        types: ["void", ["id"]],
        implementation: function () {
          var out = runHelper(["auto-run"], true, "Ejecutando configuración automática (1 Clic)...");
          refresh();
          if (out !== null) alertBox("¡Completado!", "La configuración automática terminó correctamente. Si se actualizó el EFI, reinicia tu PC.", false);
        }
      },
      "onAudioWizard:": {
        types: ["void", ["id"]],
        implementation: function () {
          runHelper(["audio-test"], false, "Reproduciendo tono de prueba en altavoces...");
          var a = $.NSAlert.alloc.init;
          a.messageText = $("Asistente Automático de Audio (AppleALC)");
          a.informativeText = $("¿Escuchaste el tono de prueba por los altavoces?\n\nSi NO sonó, puedo cambiar automáticamente al siguiente layout-id candidato en tu config.plist y validarlo con ocvalidate 1.0.8.");
          a.addButtonWithTitle($("Sí, suena perfecto"));
          a.addButtonWithTitle($("No sonó — Probar siguiente layout-id"));
          if (a.runModal === $.NSAlertSecondButtonReturn) {
            var res = runHelper(["audio-next-layout"], true, "Rotando al siguiente layout-id de AppleALC...");
            if (res !== null) alertBox("Layout-id actualizado", "Se aplicó el siguiente layout-id candidato y se validó con ocvalidate 1.0.8. Reinicia y vuelve a probar.", false);
            refresh();
          }
        }
      },
      "onS3Fix:": {
        types: ["void", ["id"]],
        implementation: function () {
          runHelper(["s3-autopatch"], true, "Ejecutando diagnóstico y autoparche S3...");
          refresh();
        }
      },
      "onEdidFix:": {
        types: ["void", ["id"]],
        implementation: function () {
          runHelper(["edid-rgb-fix"], true, "Corrigiendo EDID RGB (anti tinte verdoso)...");
        }
      },
      "onAudit:": {
        types: ["void", ["id"]],
        implementation: function () {
          runHelper(["audit"], false, "Ejecutando Auditoría Universal Profunda...");
        }
      },
      "onRefresh:": {
        types: ["void", ["id"]],
        implementation: function () { refresh(); appendLog("Estado refrescado."); }
      }
    }
  });

  var ctrl = $.UniversalCtrl.alloc.init;
  var win = $.NSWindow.alloc.initWithContentRectStyleMaskBackingDefer(
    R(0, 0, 720, 640),
    $.NSWindowStyleMaskTitled | $.NSWindowStyleMaskClosable | $.NSWindowStyleMaskMiniaturizable,
    $.NSBackingStoreBuffered, false
  );
  win.title = $("Universal Hackintosh Installer v2.0 — 1-Click Auto-Fix");
  win.center;
  var cv = win.contentView;

  cv.addSubview(makeLabel("Universal Hackintosh Installer v2.0", 24, 594, 672, 26, 18, true, false));
  st.lblMeta = makeLabel("Detectando hardware...", 24, 572, 672, 18, 11.5, false, true);
  cv.addSubview(st.lblMeta);

  st.lblPhase = makeLabel("Analizando fase...", 24, 536, 672, 24, 15, true, false);
  st.lblDesc = makeLabel("", 24, 502, 672, 32, 12, false, true);
  cv.addSubview(st.lblPhase);
  cv.addSubview(st.lblDesc);

  var y = 472;
  ["accel", "audio", "pmset", "hidpi", "antiupd", "tb4", "ssd"].forEach(function (k) {
    st.labels[k] = makeLabel("⏳  Comprobando...", 28, y, 660, 20, 12.5, false, false);
    cv.addSubview(st.labels[k]);
    y -= 23;
  });

  st.btnAuto = makeButton("▶ Iniciar Configuración Automática (1 Clic)", 24, 270, 672, 38, ctrl, "onAutoRun:", true);
  cv.addSubview(st.btnAuto);

  // Deterministic diagnostic & auto-fix tools row
  cv.addSubview(makeButton("🔊 Asistente Audio", 24, 228, 158, 30, ctrl, "onAudioWizard:", false));
  cv.addSubview(makeButton("🌙 Autoparche S3", 190, 228, 148, 30, ctrl, "onS3Fix:", false));
  cv.addSubview(makeButton("🖥 Fix EDID RGB", 346, 228, 140, 30, ctrl, "onEdidFix:", false));
  cv.addSubview(makeButton("🩺 Auditoría", 494, 228, 114, 30, ctrl, "onAudit:", false));
  cv.addSubview(makeButton("↻", 616, 228, 80, 30, ctrl, "onRefresh:", false));

  st.lblProgress = makeLabel("Listo", 24, 202, 672, 18, 11.5, true, true);
  cv.addSubview(st.lblProgress);

  var scroll = $.NSScrollView.alloc.initWithFrame(R(24, 20, 672, 176));
  scroll.hasVerticalScroller = true;
  scroll.borderType = $.NSBezelBorder;
  st.txtLog = $.NSTextView.alloc.initWithFrame(R(0, 0, 672, 176));
  st.txtLog.editable = false;
  st.txtLog.font = $.NSFont.fontWithNameSize($("Menlo"), 11);
  scroll.documentView = st.txtLog;
  cv.addSubview(scroll);

  refresh();
  if (smokeTest) {
    return "SMOKE_OK phase=" + (st.det.PHASE || "?") + " model=" + (st.det.MODEL || "?");
  }

  win.makeKeyAndOrderFront(null);
  app.activateIgnoringOtherApps(true);
  app.run;
}
