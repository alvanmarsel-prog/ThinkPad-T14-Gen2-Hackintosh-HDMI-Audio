// ============================================================================
//  ThinkPad T14 Gen 2 Intel — Metal 3 Edition Installer (macOS Cocoa / JXA)
//  Autodetección Fase 1 (Stack XeGfx Metal 3 + AMFIAnchor) / Fase 2 / Todo OK
//  + Modo Avanzado (reinstalar solo Metal 3, instalar EFI SSD, diagnóstico)
// ============================================================================

ObjC.import("Cocoa");
ObjC.import("Foundation");

function shQuote(str) { return "'" + String(str).replace(/'/g, "'\\''") + "'"; }
function makeRect(x, y, w, h) { return $.NSMakeRect(x, y, w, h); }

function makeLabel(text, x, y, w, h, fontSize, isBold, secondary) {
  var tf = $.NSTextField.alloc.initWithFrame(makeRect(x, y, w, h));
  tf.stringValue = $(text);
  tf.bezeled = false;
  tf.drawsBackground = false;
  tf.editable = false;
  tf.selectable = true;
  tf.lineBreakMode = $.NSLineBreakByWordWrapping;
  tf.font = isBold ? $.NSFont.boldSystemFontOfSize(fontSize) : $.NSFont.systemFontOfSize(fontSize);
  tf.textColor = secondary ? $.NSColor.secondaryLabelColor : $.NSColor.labelColor;
  return tf;
}

function makeButton(title, x, y, w, h, target, action, isPrimary) {
  var btn = $.NSButton.alloc.initWithFrame(makeRect(x, y, w, h));
  btn.title = $(title);
  btn.bezelStyle = $.NSBezelStyleRounded;
  btn.target = target;
  btn.action = action;
  if (isPrimary) btn.keyEquivalent = $("\r");
  return btn;
}

function run(argv) {
  var smokeTest = false;
  var rootDir = "";
  if (argv && argv.length > 0) {
    for (var i = 0; i < argv.length; i++) {
      var v = String(argv[i]);
      if (v === "--smoke-test") smokeTest = true;
      else if (!rootDir) rootDir = v;
    }
  }
  var fm = $.NSFileManager.defaultManager;
  if (!rootDir) rootDir = ObjC.unwrap(fm.currentDirectoryPath);
  var helperPath = rootDir + "/t14-m3-helper.sh";

  var app = $.NSApplication.sharedApplication;
  app.setActivationPolicy($.NSApplicationActivationPolicyRegular);
  var iconPath = rootDir + "/AppIcon.icns";
  if (fm.fileExistsAtPath($(iconPath))) {
    var img = $.NSImage.alloc.initWithContentsOfFile($(iconPath));
    if (img) app.applicationIconImage = img;
  }

  var currentApp = Application.currentApplication();
  currentApp.includeStandardAdditions = true;

  var state = { detect: {}, busy: false, win: null, lblMeta: null, lblTitle: null, lblDesc: null, lblChecks: null, btnMain: null, txtLog: null };

  function runHelper(args, asAdmin) {
    var cmd = "/bin/zsh " + shQuote(helperPath) + " " + args;
    try {
      if (asAdmin) {
        return String(currentApp.doShellScript(cmd, { administratorPrivileges: true }));
      }
      return String(currentApp.doShellScript(cmd));
    } catch (e) {
      return "[ERROR] " + String(e);
    }
  }

  function appendLog(txt) {
    if (!state.txtLog) return;
    var cur = ObjC.unwrap(state.txtLog.string) || "";
    state.txtLog.string = $(cur + txt + "\n");
    state.txtLog.scrollRangeToVisible($.NSMakeRange(state.txtLog.string.length, 0));
  }

  function refreshState() {
    var out = runHelper("auto-detect", false);
    var map = {};
    out.split(/\r?\n|\r/).forEach(function (line) {
      var idx = line.indexOf("=");
      if (idx > 0) map[line.substring(0, idx)] = line.substring(idx + 1);
    });
    state.detect = map;
    if (state.lblMeta) state.lblMeta.stringValue = $("macOS " + (map.OS_VER || "?") + "  •  " + (map.MODEL || "ThinkPad T14 Gen 2") + "  •  Metal 3 Edition v4.1.0");
    if (state.lblTitle) state.lblTitle.stringValue = $(map.PHASE_TITLE || "Estado detectado");
    if (state.lblDesc) state.lblDesc.stringValue = $(map.PHASE_DESC || "");
    if (state.btnMain) state.btnMain.title = $(map.BUTTON_LABEL || "Ejecutar");
    if (state.lblChecks) {
      function ic(k) { return map[k] === "1" ? "✅" : "⬜"; }
      var summary =
        ic("CHK_METAL3")  + " Metal 3 (XeGfx)      " +
        ic("CHK_MESH")    + " Mesh Shaders (fix)   " +
        ic("CHK_HDMI")    + " Audio HDMI v1.1.0\n" +
        ic("CHK_ANCHOR")  + " AMFIAnchor local     " +
        ic("CHK_PMSET")   + " Perfil T14           " +
        ic("CHK_SSD")     + " SSD sincronizado por app\n" +
        ic("CHK_ANTIUPD") + " Bloqueo anti-Tahoe   " +
        ic("CHK_BT")      + " Bluetooth AX201      " +
        ic("CHK_DAEMONS") + " Daemons ThinkPad";
      state.lblChecks.stringValue = $(summary);
    }
  }

  if (smokeTest) {
    var det = runHelper("auto-detect", false);
    return "SMOKE_OK\n" + det;
  }

  ObjC.registerSubclass({
    name: "T14M3Controller",
    superclass: "NSObject",
    methods: {
      "onMainAction:": {
        types: ["void", ["id"]],
        implementation: function () {
          if (state.busy) return;
          state.busy = true;
          var ph = state.detect.PHASE || "READY";
          appendLog("\n=== Ejecutando acción principal (" + ph + ") ===");
          var res = "";
          if (ph === "UPDATE_FB") res = runHelper("update-fb", true);
          else if (ph === "PHASE1") res = runHelper("auto-phase1", true);
          else if (ph === "PHASE2") res = runHelper("auto-phase2", true);
          else res = runHelper("diagnostics", false);
          appendLog(res);
          refreshState();
          state.busy = false;
        }
      },
      "onReinstallMetal3:": {
        types: ["void", ["id"]],
        implementation: function () {
          if (state.busy) return;
          state.busy = true;
          appendLog("\n=== Reinstalando/Actualizando Stack Metal 3 (NVMTLDriverXe + Mesh fix + Cursor HW Pipe B) ===");
          appendLog(runHelper("install-metal3", true));
          refreshState();
          state.busy = false;
        }
      },
      "onSyncSsdEfi:": {
        types: ["void", ["id"]],
        implementation: function () {
          if (state.busy) return;
          var dev = state.detect.INTERNAL_EFI;
          if (!dev) { appendLog("No se identificó una única EFI interna."); return; }
          state.busy = true;
          appendLog("\n=== Instalando SSD sincronizado por app interno (/dev/" + dev + ") ===");
          appendLog(runHelper("install-efi " + shQuote(dev) + " normal 1", true));
          refreshState();
          state.busy = false;
        }
      },
      "onDiagnostics:": {
        types: ["void", ["id"]],
        implementation: function () {
          appendLog("\n" + runHelper("diagnostics", false));
          refreshState();
        }
      }
    }
  });

  var ctrl = $.T14M3Controller.alloc.init;
  var win = $.NSWindow.alloc.initWithContentRectStyleMaskBackingDefer(
    makeRect(0, 0, 700, 520),
    $.NSWindowStyleMaskTitled | $.NSWindowStyleMaskClosable | $.NSWindowStyleMaskMiniaturizable,
    $.NSBackingStoreBuffered,
    false
  );
  win.title = $("ThinkPad T14 Gen 2 — Metal 3 Edition Installer (v4.1.0)");
  win.center;
  state.win = win;

  var cv = win.contentView;
  cv.addSubview(makeLabel("ThinkPad T14 Gen 2 Intel — Metal 3 Edition (v4.1.0)", 24, 474, 650, 26, 18, true, false));
  state.lblMeta = makeLabel("Detectando sistema...", 24, 452, 650, 18, 12, false, true);
  cv.addSubview(state.lblMeta);

  state.lblTitle = makeLabel("Analizando...", 24, 418, 650, 22, 14, true, false);
  cv.addSubview(state.lblTitle);
  state.lblDesc = makeLabel("", 24, 372, 650, 44, 12, false, true);
  cv.addSubview(state.lblDesc);

  state.lblChecks = makeLabel("", 24, 294, 650, 72, 12, false, false);
  state.lblChecks.font = $.NSFont.monospacedSystemFontOfSizeWeight(12, $.NSFontWeightRegular);
  cv.addSubview(state.lblChecks);

  state.btnMain = makeButton("Detectar y Ejecutar", 24, 248, 652, 36, ctrl, "onMainAction:", true);
  cv.addSubview(state.btnMain);

  cv.addSubview(makeButton("Reinstalar Stack Metal 3", 24, 210, 210, 28, ctrl, "onReinstallMetal3:", false));
  cv.addSubview(makeButton("Instalar SSD sincronizado por app", 244, 210, 216, 28, ctrl, "onSyncSsdEfi:", false));
  cv.addSubview(makeButton("Diagnóstico Completo", 470, 210, 206, 28, ctrl, "onDiagnostics:", false));

  var scroll = $.NSScrollView.alloc.initWithFrame(makeRect(24, 20, 652, 180));
  scroll.hasVerticalScroller = true;
  scroll.borderType = $.NSBezelBorder;
  var tv = $.NSTextView.alloc.initWithFrame(makeRect(0, 0, 652, 180));
  tv.editable = false;
  tv.font = $.NSFont.monospacedSystemFontOfSizeWeight(11, $.NSFontWeightRegular);
  scroll.documentView = tv;
  cv.addSubview(scroll);
  state.txtLog = tv;

  refreshState();
  appendLog("Listo. Paquete Metal 3 Edition v4.1.0 — conserva la edición Metal 2 intacta en su propio release v1.0.0.");

  win.makeKeyAndOrderFront(null);
  app.activateIgnoringOtherApps(true);
  app.run;
}
