// Generates codeless XeGfxSetupAnchor.kext (AMFIAnchorProvider) from /Library/Application Support/XeGfx Setup Signing/root.pem
// Pure JXA / Foundation (exact schema from rodgod-rr/XeGfx-intel-drivers Signer.swift)
ObjC.import("Foundation");

function hexToData(hexStr) {
  var clean = hexStr.replace(/[^0-9a-fA-F]/g, "");
  var bytes = [];
  for (var i = 0; i < clean.length; i += 2) bytes.push(parseInt(clean.slice(i, i + 2), 16));
  var b64 = "", chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  for (var k = 0; k < bytes.length; k += 3) {
    var b0 = bytes[k], b1 = k + 1 < bytes.length ? bytes[k + 1] : 0, b2 = k + 2 < bytes.length ? bytes[k + 2] : 0;
    b64 += chars[b0 >> 2] + chars[((b0 & 3) << 4) | (b1 >> 4)]
        + (k + 1 < bytes.length ? chars[((b1 & 15) << 2) | (b2 >> 6)] : "=")
        + (k + 2 < bytes.length ? chars[b2 & 63] : "=");
  }
  return $.NSData.alloc.initWithBase64EncodedStringOptions($(b64), 0);
}

function run(argv) {
  if (!argv || argv.length < 2) throw new Error("Usage: make-anchor-kext.js <root.pem> <out-kexts-dir>");
  var rootPem = String(argv[0]);
  var outDir = String(argv[1]);
  var app = Application.currentApplication();
  app.includeStandardAdditions = true;

  var skidHex = String(app.doShellScript("openssl x509 -in '" + rootPem + "' -noout -text | grep -A1 'Subject Key Identifier' | tail -n 1")).trim();
  var spkiB64 = String(app.doShellScript("openssl x509 -in '" + rootPem + "' -pubkey -noout | openssl pkey -pubin -outform DER | base64")).replace(/\s+/g, "");

  var skidData = hexToData(skidHex);
  var spkiData = $.NSData.alloc.initWithBase64EncodedStringOptions($(spkiB64), 0);
  var skidLen = Number(skidData.length);
  var spkiLen = Number(spkiData.length);
  if (skidLen !== 20) throw new Error("Invalid SKID length: " + skidLen);
  if (spkiLen < 64) throw new Error("Invalid SPKI length: " + spkiLen);

  var shortTag = skidHex.replace(/[^0-9a-fA-F]/g, "").slice(0, 8).toLowerCase();
  var engineID = "org.b00t0x.AMFIAnchor";
  var anchorID = "io.github.rodgod-rr.XeGfxSetupAnchor";

  var anchorEntry = $.NSMutableDictionary.alloc.init;
  anchorEntry.setObjectForKey($.NSNumber.numberWithBool(true), $("Enabled"));
  anchorEntry.setObjectForKey(spkiData, $("SPKI"));
  anchorEntry.setObjectForKey(skidData, $("SKID"));

  var anchors = $.NSMutableDictionary.alloc.init;
  anchors.setObjectForKey(anchorEntry, $("xegfx-setup"));

  var cfg = $.NSMutableDictionary.alloc.init;
  cfg.setObjectForKey($.NSNumber.numberWithInteger(1), $("SchemaVersion"));
  cfg.setObjectForKey(anchors, $("Anchors"));

  var pers = $.NSMutableDictionary.alloc.init;
  pers.setObjectForKey($(engineID), $("CFBundleIdentifier"));
  pers.setObjectForKey($("AMFIAnchorProvider"), $("IOClass"));
  pers.setObjectForKey($("IOResources"), $("IOProviderClass"));
  pers.setObjectForKey($("IOKit"), $("IOResourceMatch"));
  pers.setObjectForKey($(anchorID), $("IOMatchCategory"));
  pers.setObjectForKey($(anchorID), $("AMFIAnchorProviderID"));
  pers.setObjectForKey(cfg, $("AMFIAnchorConfig"));

  var persDict = $.NSMutableDictionary.alloc.init;
  persDict.setObjectForKey(pers, $(anchorID));

  var libs = $.NSMutableDictionary.alloc.init;
  libs.setObjectForKey($("0.1.0"), $(engineID));

  var info = $.NSMutableDictionary.alloc.init;
  info.setObjectForKey($(anchorID), $("CFBundleIdentifier"));
  info.setObjectForKey($("XeGfxSetupAnchor"), $("CFBundleName"));
  info.setObjectForKey($("1.0.0"), $("CFBundleVersion"));
  info.setObjectForKey($("1.0.0-" + shortTag), $("CFBundleShortVersionString"));
  info.setObjectForKey($("KEXT"), $("CFBundlePackageType"));
  info.setObjectForKey($("Root"), $("OSBundleRequired"));
  info.setObjectForKey(libs, $("OSBundleLibraries"));
  info.setObjectForKey(persDict, $("IOKitPersonalities"));

  var fm = $.NSFileManager.defaultManager;
  var kextPath = outDir + "/XeGfxSetupAnchor.kext";
  fm.removeItemAtPathError($(kextPath), $());
  fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError($(kextPath + "/Contents"), true, $(), $());
  var plistData = $.NSPropertyListSerialization.dataWithPropertyListFormatOptionsError(info, 100, 0, $());
  plistData.writeToFileAtomically($(kextPath + "/Contents/Info.plist"), true);
  return "OK XeGfxSetupAnchor.kext (1.0.0-" + shortTag + ") -> " + kextPath;
}
