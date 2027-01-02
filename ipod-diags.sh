#!/bin/bash
# ipod-diags.sh - read-only diagnostics for an iPod touch (5th generation)
#
# Uses cfgutil (from Apple Configurator), libimobiledevice, or both. Works on
# macOS Catalina and later. Makes an easy-to-read report.html, a plain
# report.txt, a syscfg.txt, and a raw folder with everything returned.
#
# Nothing here erases, restores, updates or changes settings on the iPod.
#
# Usage:  bash ipod-diags.sh [-s seconds] [-o folder] [-a] [-i] [-n] [-c]
#   -s  seconds of live system log to record (default 20, 0 = skip)
#   -o  where to put the report folder (default: Desktop)
#   -a  allow any iPhone/iPad/iPod, not only the 5th gen iPod touch
#   -i  show full serial numbers and IDs in the report (default: hidden)
#   -n  don't open the report when it's done
#   -c  syscfg only: print the factory values and skip everything else

set -u

WANTED="iPod5,1"
LOG_SECONDS=20
OUT_ROOT="$HOME/Desktop"
ANY_DEVICE=0
SHOW_IDS=0
OPEN_IT=1
SYSCFG_ONLY=0

usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; }
die()   { printf '\nStopped: %s\n' "$1" >&2; exit 1; }
step()  { printf '%s\n' "-> $1"; }

while getopts "s:o:ainch" opt; do
  case "$opt" in
    s) LOG_SECONDS=$OPTARG ;;
    o) OUT_ROOT=$OPTARG ;;
    a) ANY_DEVICE=1 ;;
    i) SHOW_IDS=1 ;;
    n) OPEN_IT=0 ;;
    c) SYSCFG_ONLY=1 ;;
    h) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
done
case "$LOG_SECONDS" in ''|*[!0-9]*) die "-s needs a whole number of seconds." ;; esac

[ "$(uname)" = "Darwin" ] || die "this needs a Mac."

# ---------- find the tools ----------
CFGUTIL=""
for c in "$(command -v cfgutil 2>/dev/null)" \
         "/Applications/Apple Configurator.app/Contents/MacOS/cfgutil" \
         "/Applications/Apple Configurator 2.app/Contents/MacOS/cfgutil"; do
  if [ -n "$c" ] && [ -x "$c" ]; then CFGUTIL=$c; break; fi
done
for d in /opt/local/bin /opt/homebrew/bin /usr/local/bin "$HOME/.homebrew/bin"; do
  [ -d "$d" ] && PATH="$PATH:$d"
done
TOOLS=0
command -v ideviceinfo >/dev/null 2>&1 && TOOLS=1
[ -n "$CFGUTIL" ] || [ "$TOOLS" -eq 1 ] || die "no iPod tools found. Run the one-line setup command from the README first."

TMP=$(mktemp -d "${TMPDIR:-/tmp}/ipod-diags.XXXXXX") || die "couldn't make a temporary folder."
CHILD=""
cleanup() {
  [ -n "$CHILD" ] && kill "$CHILD" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# limited SECONDS OUTFILE ERRFILE command...   (macOS has no timeout command)
# Returns 124 if the command had to be stopped.
limited() {
  local limit=$1 out=$2 err=$3 end rc; shift 3
  "$@" >"$out" 2>"$err" </dev/null &
  CHILD=$!
  end=$((SECONDS + limit))
  while kill -0 "$CHILD" 2>/dev/null; do
    if [ "$SECONDS" -ge "$end" ]; then
      kill "$CHILD" 2>/dev/null; sleep 1; kill -9 "$CHILD" 2>/dev/null
      wait "$CHILD" 2>/dev/null; CHILD=""
      return 124
    fi
    sleep 0.2
  done
  wait "$CHILD" 2>/dev/null; rc=$?
  CHILD=""
  return $rc
}

# ---------- report builder (JavaScript is built into macOS) ----------
cat >"$TMP/report.js" <<'JS'
var MAC = typeof ObjC !== 'undefined';
function readFile(path) {
  if (!MAC) { try { return require('fs').readFileSync(path, 'utf8'); } catch (e) { return ''; } }
  ObjC.import('Foundation');
  var s = $.NSString.stringWithContentsOfFileEncodingError(path, 4, null);      // UTF-8
  if (s.isNil()) s = $.NSString.stringWithContentsOfFileEncodingError(path, 5, null); // Latin-1
  return s.isNil() ? '' : ObjC.unwrap(s);
}
// cfgutil can print more than one JSON object, one per line.
function cfgOutput(text) {
  var found = [];
  try { found.push(JSON.parse(text)); } catch (e) {
    text.split('\n').forEach(function (line) { try { found.push(JSON.parse(line)); } catch (e2) {} });
  }
  for (var i = 0; i < found.length; i++) if (found[i] && found[i].Output) return found[i].Output;
  return {};
}
// Small XML property list reader.
function plist(text) {
  var start = text.search(/<plist|<dict/), toks = [], m, i = 0;
  if (start < 0) return {};
  var re = /<(\/?)(dict|array|key|string|integer|real|true|false|data|date)\s*(\/?)>([^<]*)/g;
  text = text.slice(start);
  while ((m = re.exec(text))) toks.push({ end: !!m[1], tag: m[2], empty: !!m[3], text: m[4] });
  function plain(s) {
    return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&');
  }
  function value() {
    var t = toks[i++], out, k;
    if (!t) return null;
    if (t.tag === 'true' || t.tag === 'false') return t.tag === 'true';
    if (t.tag === 'dict') {
      out = {};
      if (t.empty) return out;
      while (toks[i] && !toks[i].end) { k = plain(toks[i].text); i += 2; out[k] = value(); }
      i++; return out;
    }
    if (t.tag === 'array') {
      out = [];
      if (t.empty) return out;
      while (toks[i] && !toks[i].end) out.push(value());
      i++; return out;
    }
    if (!t.empty) i++;
    if (t.tag === 'data') return { b64: t.text.replace(/\s+/g, '') };
    if (t.tag === 'integer' || t.tag === 'real') return Number(t.text);
    return plain(t.text).trim();
  }
  return value() || {};
}
function find(o, key) {
  if (!o || typeof o !== 'object') return undefined;
  if (typeof o[key] === 'number' || typeof o[key] === 'boolean') return o[key];
  for (var k in o) { var r = find(o[k], key); if (r !== undefined) return r; }
  return undefined;
}
function firstOf(o, keys) {
  for (var i = 0; i < keys.length; i++) { var v = find(o, keys[i]); if (v !== undefined) return v; }
  return undefined;
}
function size(n) { return n >= 1e9 ? (n / 1e9).toFixed(2) + ' GB' : (n / 1e6).toFixed(1) + ' MB'; }
function label(k) {
  return k.replace(/_/g, ' ').replace(/([a-z\d])([A-Z])/g, '$1 $2').replace(/([A-Z]+)([A-Z][a-z])/g, '$1 $2')
    .replace(/^./, function (c) { return c.toUpperCase(); }).replace(/\bWi Fi\b/i, 'Wi-Fi');
}
var PRIVATE = /serial|udid|unique|ecid|address|imei|meid|iccid|imsi|phonenumber|dieid|guid|uuid/i;
function tidy(k, v, showIds) {
  if (v === true) return 'Yes';
  if (v === false) return 'No';
  if (!showIds && PRIVATE.test(k)) { v = String(v); return v.length > 8 ? '****' + v.slice(-4) : '****'; }
  if (typeof v === 'number') {
    if (/^battery(current|level).*/i.test(k) && v <= 100) return v + '%';
    if (/usage$/i.test(k) || (v > 1e6 && /disk|space|capacity|available|reserved/i.test(k))) return size(v);
    if (/since1970$/i.test(k)) return new Date(v * 1000).toString().replace(/ GMT.*/, '');
  }
  return String(v);
}
// ---- SysCfg: the factory values that Apple's diags prints, as far as iOS shares them ----
function bytes(b64) {
  var abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/', out = [], buf = 0, n = 0;
  for (var i = 0; i < b64.length; i++) {
    var x = abc.indexOf(b64.charAt(i));
    if (x < 0) continue;
    buf = ((buf << 6) | x) & 0xfffff; n += 6;
    if (n >= 8) { n -= 8; out.push((buf >> n) & 255); }
  }
  return out;
}
// Text stays text. Binary becomes hex. All-zero data counts as empty.
function readable(v) {
  if (v === null || v === undefined || typeof v === 'boolean') return '';
  if (typeof v !== 'object') return String(v).trim();
  return 'b64' in v ? fromBytes(bytes(v.b64)) : '';
}
function hex(b) { return b.map(function (c) { return (c < 16 ? '0' : '') + c.toString(16); }).join(' '); }
function fromBytes(b, full) {
  var end = b.length;
  while (end && !b[end - 1]) end--;
  if (!end) return '';
  var head = b.slice(0, end);
  if (end > 2 && head.every(function (c) { return c > 31 && c < 127; })) return String.fromCharCode.apply(null, head.slice(0, 2000));
  return full || b.length <= 32 ? hex(b) : hex(b.slice(0, 32)) + ' ... (' + b.length + ' bytes)';
}
function index(o, map) {
  for (var k in o) {
    var v = o[k], id = k.toLowerCase();
    if (v && typeof v === 'object' && !('b64' in v)) index(v, map);
    else if (!(id in map)) { var t = readable(v); if (t) map[id] = t; }
  }
  return map;
}
// Key, meaning, then where to look: i device info, g MobileGestalt, b battery, t device tree, s hardware registry.
var SYSCFG = [
  ['SrNm', 'Serial number', 'i:SerialNumber|g:SerialNumber|t:serial-number'],
  ['MLB#', 'Logic board serial', 'i:MLBSerialNumber|g:MLBSerialNumber|t:mlb-serial-number'],
  ['Mod#', 'Model number', 'i:ModelNumber|g:ModelNumber|t:model-number'],
  ['Regn', 'Region', 'i:RegionInfo|g:RegionInfo|t:region-info'],
  ['RMd#', 'Regulatory model', 'i:RegulatoryModelNumber|g:RegulatoryModelNumber|t:regulatory-model-number'],
  ['CFG#', 'Configuration number', 'g:ConfigNumber|t:config-number'],
  ['WMac', 'Wi-Fi address', 'i:WiFiAddress|g:WifiAddress'],
  ['BMac', 'Bluetooth address', 'i:BluetoothAddress|g:BluetoothAddress'],
  ['EMac', 'Ethernet address', 'i:EthernetAddress|g:EthernetMacAddress'],
  ['Batt', 'Battery serial', 'b:BatterySerialNumber|b:Serial|g:BatterySerialNumber'],
  ['LCM#', 'Display serial', 'g:RawPanelSerialNumber|t:raw-panel-serial-number'],
  ['MtSN', 'Touch panel serial', 's:Multitouch Serial Number|s:MultitouchSerialNumber'],
  ['FCMS', 'Front camera serial', 's:FrontCameraModuleSerialNumString|s:FrontCameraSerialNumber'],
  ['BCMS', 'Back camera serial', 's:BackCameraModuleSerialNumString|s:BackCameraSerialNumber'],
  ['DClr', 'Device color', 'i:DeviceColor|g:DeviceColor'],
  ['CLHS', 'Housing color', 'i:DeviceEnclosureColor|g:DeviceEnclosureColor'],
  ['CLCG', 'Cover glass color', 'g:DeviceCoverGlassColor|t:cover-glass-color'],
  ['SwBh', 'Software behaviour bits', 'g:SoftwareBehavior|t:software-behavior'],
  ['MtCl', 'Touch calibration', 't:multi-touch-calibration|s:multi-touch-calibration'],
  ['WCAL', 'Wi-Fi calibration', 't:wifi-calibration-msf|t:wifi-calibration'],
  ['BTTx', 'Bluetooth send calibration', 't:bluetooth-tx-calibration'],
  ['BTRx', 'Bluetooth receive calibration', 't:bluetooth-rx-calibration']
];
// Names for keys that only appear when iOS shares its whole syscfg copy.
var NAMES = {
  MLBN: 'Logic board serial', NvSn: 'Chip serial', NSrN: 'Touch ID serial', FCMB: 'Front camera board', BCMB: 'Back camera board',
  CGSp: 'Cover glass type', MdlC: 'Wi-Fi module setup', FwId: 'Firmware ID', HwId: 'Hardware ID', HwVr: 'Hardware version', SwVr: 'Original software version',
  AICl: 'Accelerometer interrupt calibration', ARot: 'Accelerometer rotation calibration', ASCl: 'Accelerometer sensitivity calibration', LTAO: 'Accelerometer cold offset',
  GICl: 'Gyro interrupt calibration', GRot: 'Gyro rotation calibration', GSCl: 'Gyro sensitivity calibration', GSCi: 'Gyro sensitivity (inverse)', GTCl: 'Gyro trim calibration', GYTT: 'Gyro temperature calibration',
  CSCM: 'Compass calibration', CDCC: 'Compass range calibration', CVCC: 'Compass USB power calibration', GLCl: 'Screen gamma calibration', BLCl: 'Backlight calibration', DBCl: 'Screen backlight calibration', DTCl: 'Screen temperature calibration',
  BCAR: 'Back camera focus calibration', STRB: 'Camera flash calibration', LSCI: 'Light sensor calibration', PxCl: 'Proximity calibration', SpCl: 'Speaker calibration', VBCA: 'Speaker setup', VBST: 'Speaker setup', VPBR: 'Speaker setup',
  CBAT: 'Charger limit calibration', FG2G: 'Wi-Fi 2.4 GHz calibration', W24R: 'Wi-Fi 2.4 GHz receive calibration', WRxT: 'Wi-Fi temperature calibration', BCAL: 'Bluetooth calibration', PRTT: 'Pressure calibration', SPPO: 'Pressure offset calibration'
};
SYSCFG.forEach(function (k) { NAMES[k[0]] = k[1]; });
function findData(o, names) {
  for (var k in o) {
    var v = o[k];
    if (!v || typeof v !== 'object') continue;
    if ('b64' in v) { if (names.indexOf(k) >= 0) return v; }
    else { var r = findData(v, names); if (r) return r; }
  }
  return null;
}
// SysCfg layout: a 24-byte header, then 20-byte entries. Each has a 4-byte key and
// 16 bytes of data, or the marker CNTB with the key, size and position of longer data.
function parseSyscfg(v) {
  if (!v) return {};
  var b = bytes(v.b64), out = {};
  function num(i) { return (b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24) >>> 0; }
  function tag(i) { return String.fromCharCode(b[i + 3], b[i + 2], b[i + 1], b[i]); }
  if (b.length < 24 || tag(0) !== 'SCfg') return {};
  for (var n = 0, i = 24; n < num(20) && i + 20 <= b.length; n++, i += 20) {
    var key = tag(i), data = b.slice(i + 4, i + 20);
    if (key === 'CNTB') { key = tag(i + 4); data = b.slice(num(i + 12), num(i + 12) + num(i + 8)); }
    if (/^[ -~]{4}$/.test(key) && !(key in out)) out[key] = data;
  }
  return out;
}
function syscfg(dir, ecid, full) {
  var raw = dir + '/raw/', map = {}, rows = [], missing = [], extra = [], used = {}, have = {}, real = {};
  var gestalt = plist(readFile(raw + 'gestalt.plist')), tree = plist(readFile(raw + 'device-tree.plist')), reg = plist(readFile(raw + 'io-registry.plist'));
  map.i = index(cfgOutput(readFile(raw + 'configurator.json'))[ecid] || {}, index(plist(readFile(raw + 'device.plist')), {}));
  map.g = index(gestalt, {});
  map.b = index(plist(readFile(raw + 'battery-ioreg.plist')), {});
  map.t = index(tree, {});
  map.s = index(reg, {});
  // The whole syscfg, if any of these has it.
  [plist(readFile(raw + 'syscfg-entry.plist')), reg, tree, gestalt].forEach(function (src) {
    if (!Object.keys(real).length) real = parseSyscfg(findData(src, ['AppleDiagnosticDataSysCfg', 'syscfg-v2-data', 'SysCfg']));
  });
  var whole = Object.keys(real).length, dict = (gestalt.MobileGestalt || gestalt).SysCfgDict || {};
  SYSCFG.forEach(function (k) {
    var mac = /Mac$/.test(k[0]), value = '', list = real[k[0]];
    if (list && !mac) value = fromBytes(list, full);
    if (!value) value = readable(dict[k[0]]);
    k[2].split('|').forEach(function (p) {
      var id = p.slice(2).toLowerCase();
      if (!value && map[p.charAt(0)][id]) value = map[p.charAt(0)][id];
      if (p.charAt(0) === 't') used[id] = 1;
    });
    if (!value && mac && list) value = hex(list.slice(0, 6)).replace(/ /g, ':');
    if (value) { have[k[0]] = 1; rows.push([k[0], value, k[1]]); } else if (!list) missing.push(k[0]);
  });
  [real, dict].forEach(function (src) {
    Object.keys(src).forEach(function (k) {
      if (have[k]) return;
      have[k] = 1;
      rows.push([k, (Array.isArray(src[k]) ? fromBytes(src[k], full) : readable(src[k])) || '(empty)', NAMES[k] || '']);
    });
  });
  Object.keys(map.t).sort().forEach(function (k) {
    if (!used[k] && k !== 'syscfg-v2-data' && extra.length < 80 && /calib|syscfg|serial|module|panel|colou?r|housing|cover|config-n|region|regulat|mac-addr|unique|die-id|chip-id|board-id|vendor|manufact|software-b|version/.test(k)) extra.push([k, map.t[k]]);
  });
  return { rows: rows, extra: extra, missing: missing, whole: whole };
}
function syscfgText(a, full) {
  var c = syscfg(a.dir, a.ecid, full), o = ['SYSCFG', a.name + ' (' + a.type + ')', ''];
  if (!c.rows.length) return o.concat('Nothing returned. Unlock the iPod, tap Trust, and run this again.').join('\n');
  o.push(c.whole ? 'iOS shared its whole syscfg: ' + c.whole + ' keys.' : 'iOS didn\'t share its whole syscfg, so these are the values it reports one by one.', '');
  c.rows.forEach(function (x) { o.push(x[0] + ': ' + pad(x[1], 26) + (x[2] ? '  ' + x[2] : '')); });
  if (c.missing.length) o.push('', (c.whole ? 'Not in this syscfg: ' : 'Not shared by iOS: ') + c.missing.join(' ') + (c.whole ? '' : ', and most calibration data'));
  if (c.extra.length) o.push('', 'More factory data, from the device tree:');
  c.extra.forEach(function (x) { o.push('  ' + pad(x[0], 32) + '  ' + x[1]); });
  o.push('');
  if (!full) o.push('Long values are cut short here. syscfg.txt has them in full.');
  o.push('These are full serial numbers. Keep them private.');
  return o.join('\n');
}
var GROUPS = [
  ['Battery', /battery|charg|power|external/i],
  ['Storage', /disk|storage|space|usage$|capacity|nand|data(available|reserved|capacity)/i],
  ['Network', /address|wi-?fi|bluetooth|phonenumber|imei|ethernet|baseband|\bsim|carrier/i],
  ['Software', /version|build|activation|boot|language|locale|time|firmware/i],
  ['Security and management', /pair|supervis|profile|passcode|password|trust|cloud|mdm|host|lock|organi[sz]ation|prohibit/i],
  ['Device', /name|serial|udid|ecid|unique|model|type|class|colou?r|hardware|chip|board|cpu|region|die/i],
  ['Other', /./]
];
function topList(counts, n) {
  return Object.keys(counts).sort(function (a, b) { return counts[b] - counts[a]; }).slice(0, n)
    .map(function (k) { return [k, counts[k] + (counts[k] === 1 ? ' time' : ' times')]; });
}

function build(a) {
  var dir = a.dir, raw = dir + '/raw/', checks = [], sections = [];
  var cfg = cfgOutput(readFile(raw + 'configurator.json'))[a.ecid] || {};
  var info = plist(readFile(raw + 'device.plist')), level = plist(readFile(raw + 'battery-level.plist'));
  var disk = plist(readFile(raw + 'storage.plist')), nand = plist(readFile(raw + 'nand.plist'));
  var reg = plist(readFile(raw + 'battery-ioreg.plist')), gas = plist(readFile(raw + 'battery-gasgauge.plist'));
  function check(state, name, text) { checks.push({ state: state, name: name, text: text }); }

  // Everything that is a simple value, once each, sorted into groups.
  var seen = {}, groups = {}, all = {}, apps = [];
  [cfg, info, level, disk].forEach(function (src) {
    Object.keys(src).sort().forEach(function (k) {
      var v = src[k], id = k.toLowerCase();
      if (/^installedapps$/i.test(k) && Array.isArray(v)) { apps = v; return; }
      if (Array.isArray(v) && v.every(function (x) { return typeof x !== 'object'; })) v = v.length ? v.join(', ') : 'None';
      if (v === null || v === undefined || v === '' || typeof v === 'object' || seen[id]) return;
      if (typeof v === 'string' && v.length > 160) return;
      seen[id] = 1; all[id] = v;
      for (var i = 0; i < GROUPS.length; i++) if (GROUPS[i][1].test(k)) {
        (groups[GROUPS[i][0]] = groups[GROUPS[i][0]] || []).push([label(k), tidy(k, v, a.showIds)]); break;
      }
    });
  });

  // Battery
  var bRows = [], bBar = null, src = [reg, gas], full, design;
  for (var i = 0; i < 2 && !full; i++) {
    var f = firstOf(src[i], ['AppleRawMaxCapacity', 'FullChargeCapacity', 'MaxCapacity']), g = find(src[i], 'DesignCapacity');
    if (f > 100 && g > 100) { full = f; design = g; }
  }
  var cycles = firstOf([reg, gas], ['CycleCount']), temp = find(reg, 'Temperature'), volt = find(reg, 'Voltage');
  var amps = firstOf(reg, ['InstantAmperage', 'Amperage']);
  if (full) {
    var pct = Math.round(full * 100 / design);
    bRows.push(['Capacity left', full + ' mAh of ' + design + ' mAh when new (' + pct + '%)']);
    bBar = { pct: Math.min(pct, 100), text: pct + '% of original battery capacity' };
    check(pct >= 80 ? 'GOOD' : pct >= 60 ? 'CHECK' : 'PROBLEM', 'Battery health',
      pct + '% of its original capacity' + (pct >= 80 ? '.' : pct >= 60 ? '. Worn, so it runs out sooner.' : '. Very worn. A new battery would help.'));
  } else check('NO DATA', 'Battery health', a.tools ? "The iPod didn't share battery wear numbers." : 'Needs libimobiledevice (brew install libimobiledevice).');
  if (cycles !== undefined) bRows.push(['Charge cycles', String(cycles)]);
  if (temp > 1000) {
    temp = temp / 100;
    bRows.push(['Temperature', temp.toFixed(1) + ' C (' + (temp * 9 / 5 + 32).toFixed(0) + ' F)']);
    if (temp >= 45) check('PROBLEM', 'Battery temperature', temp.toFixed(1) + ' C. Unplug it and let it cool down.');
  }
  if (volt > 1000) bRows.push(['Voltage', (volt / 1000).toFixed(2) + ' V']);
  if (amps !== undefined && Math.abs(amps) < 10000) bRows.push(['Current', amps + ' mA' + (amps < 0 ? ' (draining)' : amps > 0 ? ' (charging)' : '')]);
  sections.push({ title: 'Battery', rows: bRows.concat(groups.Battery || []), bar: bBar });

  // Storage
  var total = all.totaldiskcapacity, free, sBar = null;
  ['amountdataavailable', 'totaldataavailable', 'totalspaceavailable'].forEach(function (k) { if (free === undefined) free = all[k]; });
  if (free === undefined) Object.keys(all).forEach(function (k) { if (free === undefined && typeof all[k] === 'number' && /(space|disk).*(avail|free)|free.*(space|disk)/.test(k)) free = all[k]; });
  if (total > 0 && free >= 0) {
    var used = Math.round((total - free) * 100 / total);
    sBar = { pct: used, text: used + '% used, ' + size(free) + ' free of ' + size(total) };
    check(free < 5e8 ? 'PROBLEM' : free < total * 0.1 ? 'CHECK' : 'GOOD', 'Storage', size(free) + ' free of ' + size(total) + (free < total * 0.1 ? '. Nearly full, which can slow it down.' : '.'));
  } else check('NO DATA', 'Storage', "The iPod didn't report free space.");
  var flash = [];
  (function walk(o) {
    Object.keys(o || {}).forEach(function (k) {
      if (o[k] && typeof o[k] === 'object') { if (!('b64' in o[k])) walk(o[k]); }
      else if (o[k] !== null && k !== 'Status') flash.push(['Flash: ' + label(k), tidy(k, o[k], a.showIds)]);
    });
  })(nand);
  sections.push({ title: 'Storage', rows: (groups.Storage || []).concat(flash.slice(0, 20)), bar: sBar });

  // Software
  var ios = String(all.firmwareversion || all.productversion || '');
  if (ios && a.type === 'iPod5,1') {
    check(/^9\.3\.5/.test(ios) ? 'GOOD' : 'CHECK', 'iOS version', ios + (/^9\.3\.5/.test(ios) ? ', the newest this model can run.' : '. This model can run up to 9.3.5.'));
  } else if (ios) check('GOOD', 'iOS version', ios);
  var act = all.activationstate;
  if (act) check(/^(activated|factoryactivated)$/i.test(act) ? 'GOOD' : 'CHECK', 'Activation', String(act));

  // Crash logs
  var files = readFile(a.list).split('\n').filter(Boolean), kinds = {}, panics = [], resets = [], lowmem = 0, days = [];
  files.forEach(function (path) {
    var name = path.split('/').pop(), d = name.match(/(\d{4}-\d{2}-\d{2})-(\d{2})(\d{2})/), when = d ? d[1] + ' ' + d[2] + ':' + d[3] : 'unknown date';
    if (d) days.push(when);
    if (/panic/i.test(name)) panics.push([when, path]);
    else if (/^resetcounter/i.test(name)) resets.push(when);
    else if (/^(lowmemory|jetsamevent)/i.test(name)) lowmem++;
    else if (d) { var app = name.slice(0, d.index).replace(/[_.-]+$/, '') || name; kinds[app] = (kinds[app] || 0) + 1; }
  });
  if (a.crash === 'skipped') {
    check('NO DATA', 'Crashes', 'Needs libimobiledevice (brew install libimobiledevice).');
  } else {
    var partial = a.crash === 'partial' ? ' Copying had trouble, so some may be missing.' : '';
    days.sort(); panics.sort().reverse(); resets.sort().reverse();
    check(partial && !files.length ? 'NO DATA' : panics.length > 2 ? 'PROBLEM' : panics.length ? 'CHECK' : 'GOOD', 'Kernel panics', panics.length + ' found.' + (panics.length ? ' Latest: ' + panics[0][0] + '.' : '') + (panics.length > 2 ? ' This many can point to hardware.' : '') + partial);
    check(partial && !files.length ? 'NO DATA' : resets.length > 2 ? 'PROBLEM' : resets.length ? 'CHECK' : 'GOOD', 'Unexpected restarts', resets.length + ' found.' + (resets.length ? ' Latest: ' + resets[0] + '.' : '') + (resets.length > 2 ? ' This many can point to the battery or power.' : ''));
    var cRows = [['Crash files copied', String(files.length)], ['Kernel panics', String(panics.length)], ['Unexpected restarts', String(resets.length)], ['Ran out of memory', lowmem + ' (common on old devices)']];
    if (days.length) cRows.push(['Oldest and newest', days[0] + ' to ' + days[days.length - 1]]);
    sections.push({ title: 'Crashes', rows: cRows });
    if (Object.keys(kinds).length) sections.push({ title: 'What crashes most', rows: topList(kinds, 15) });
    if (panics.length) sections.push({ title: 'Latest kernel panics', rows: panics.slice(0, 5).map(function (p) {
      var t = readFile(p[1]), m = t.match(/panic\s*\(cpu[^\n]{0,260}/) || t.match(/"panicString"\s*:\s*"([^"]{0,260})/);
      return [p[0], m ? (m[1] || m[0]).replace(/\\n/g, ' ') : 'No reason recorded'];
    }) });
  }

  // Live log
  var log = readFile(raw + 'syslog.txt').split('\n').filter(Boolean), levels = {}, procs = {}, msgs = {};
  log.forEach(function (line) {
    var m = line.match(/^\w{3}\s+\d+ [\d:]+ .*?([\w.\-]+)(?:\([^)]*\))?\[\d+\][^<]*<(\w+)>:? ?(.*)/);
    if (!m) return;
    levels[m[2]] = (levels[m[2]] || 0) + 1;
    if (!/^(error|critical|alert|emergency)$/i.test(m[2])) return;
    procs[m[1]] = (procs[m[1]] || 0) + 1;
    var msg = m[1] + ': ' + m[3].replace(/0x[0-9a-f]+/gi, '#').replace(/\d{3,}/g, '#').slice(0, 180);
    msgs[msg] = (msgs[msg] || 0) + 1;
  });
  if (a.seconds > 0) {
    var lRows = [['Recorded', a.seconds + ' seconds, ' + log.length + ' lines']];
    Object.keys(levels).sort().forEach(function (k) { lRows.push([k + ' lines', String(levels[k])]); });
    sections.push({ title: 'Live log', rows: lRows });
    if (Object.keys(procs).length) sections.push({ title: 'Parts of iOS logging errors', rows: topList(procs, 10) });
    if (Object.keys(msgs).length) sections.push({ title: 'Most common errors (some are normal)', rows: topList(msgs, 10) });
  }

  ['Device', 'Software', 'Network', 'Security and management', 'Other'].forEach(function (g) {
    if (groups[g]) sections.push({ title: g, rows: groups[g] });
  });
  if (apps.length) sections.push({ title: 'Installed apps (' + apps.length + ')', rows: apps.map(function (x) {
    if (typeof x !== 'object' || !x) return [String(x), ''];
    return [String(x.displayName || x.itunesName || x.name || x.bundleIdentifier || 'Unknown'), String(x.displayVersion || x.bundleVersion || x.version || '')];
  }).sort(function (p, q) { return p[0].toLowerCase() < q[0].toLowerCase() ? -1 : 1; }) });
  var sc = syscfg(dir, a.ecid);
  if (sc.rows.length) sections.push({ title: 'SysCfg (factory values)', rows: sc.rows.map(function (x) {
    var hide = !a.showIds && x[1] !== '(empty)' && !/^(Mod#|Regn|RMd#|CFG#|DClr|CLHS|CLCG|CGSp|SwBh|HwVr|SwVr|HwId|FwId)$/.test(x[0]) && !/calibration|setup/.test(x[2]);
    return [x[0] + (x[2] ? '  ' + x[2] : ''), hide ? '****' + (x[1].length > 8 ? x[1].slice(-4) : '') : x[1]];
  }).concat(sc.missing.length ? [[sc.whole ? 'Not in this syscfg' : 'Not shared by iOS', sc.missing.join(', ')]] : []) });
  if (a.cfgutil && !Object.keys(cfg).length) check('CHECK', 'Apple Configurator', 'It returned nothing. Unlock the iPod, tap Trust, and run this again.');
  var order = { PROBLEM: 0, CHECK: 1, GOOD: 2, 'NO DATA': 3 };
  checks.sort(function (p, q) { return order[p.state] - order[q.state]; });
  return { checks: checks, sections: sections.filter(function (s) { return s.rows.length; }) };
}
var HAND = ['Touch: drag an app icon over the whole screen. It should never drop.',
  'Screen: open a white photo and a black photo. Look for lines or spots.',
  'Buttons: Home, Sleep/Wake, Volume up and down.',
  'Sound: speaker, headphone jack, and a Voice Memo for the microphone.',
  'Cameras: front, and rear if it has one.',
  'Wi-Fi and Bluetooth: join a network, pair something.',
  'Motion: turn it sideways with rotation lock off.'];
function summary(r) {
  var bad = r.checks.filter(function (c) { return c.state === 'PROBLEM'; }).length, look = r.checks.filter(function (c) { return c.state === 'CHECK'; }).length;
  if (bad) return bad + (bad === 1 ? ' problem' : ' problems') + ' found' + (look ? ', and ' + look + ' more to check' : '') + '.';
  return look ? look + (look === 1 ? ' thing' : ' things') + ' to check.' : 'No problems found' + (r.checks.some(function (c) { return c.state === 'NO DATA'; }) ? ' in what could be checked.' : '.');
}
function pad(s, n) { while (s.length < n) s += ' '; return s; }
function text(a, r) {
  var o = ['IPOD DIAGNOSTICS', a.name + ' (' + a.type + ')', a.date, '', summary(r), ''];
  r.checks.forEach(function (c) { o.push('  ' + pad('[' + c.state + ']', 11) + pad(c.name, 22) + c.text); });
  r.sections.forEach(function (s) {
    o.push('', s.title.toUpperCase(), new Array(s.title.length + 1).join('-'));
    if (s.bar) o.push('  [' + pad(new Array(Math.round(s.bar.pct / 5) + 1).join('#'), 20) + '] ' + s.bar.text);
    s.rows.forEach(function (x) { o.push('  ' + pad(x[0], 34) + ' ' + x[1]); });
  });
  o.push('', 'CHECK BY HAND (USB can\'t test these)', '-------------------------------------');
  HAND.forEach(function (h) { o.push('  [ ] ' + h); });
  return o.join('\n');
}
function html(a, r) {
  function e(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }
  var css = ':root{color-scheme:light dark;--bg:#f5f5f7;--card:#fff;--ink:#1d1d1f;--dim:#62626a;--line:#e2e2e7;--good:#1a7f37;--check:#8a5a00;--bad:#c3271b;--bar:#0a66c2}' +
    '@media(prefers-color-scheme:dark){:root{--bg:#161618;--card:#222225;--ink:#f2f2f4;--dim:#a5a5ad;--line:#38383d;--good:#5dd37c;--check:#f0b94a;--bad:#ff8378;--bar:#5aa9f5}}' +
    '*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 -apple-system,system-ui,sans-serif}main{max-width:820px;margin:0 auto;padding:40px 20px 64px}' +
    'h1{font-size:30px;line-height:1.2;margin:0}h2{font-size:18px;margin:0}p{margin:4px 0 0;color:var(--dim)}.sum{font-size:20px;color:var(--ink);margin:20px 0 12px;font-weight:600}' +
    'section,details{background:var(--card);border:1px solid var(--line);border-radius:12px;margin:12px 0;padding:16px 20px}summary{cursor:pointer;font-size:18px;font-weight:600}' +
    'table{width:100%;border-collapse:collapse;margin-top:8px}td{padding:8px 0;border-top:1px solid var(--line);vertical-align:top;word-break:break-word;overflow-wrap:anywhere}tr:first-child td{border-top:0}td:first-child{width:42%;padding-right:16px;color:var(--dim)}' +
    '.checks td:first-child{width:96px;font-weight:700;font-size:13px;line-height:24px}.checks td:nth-child(2){width:180px;font-weight:600;padding-right:16px}.GOOD{color:var(--good)!important}.CHECK{color:var(--check)!important}.PROBLEM{color:var(--bad)!important}' +
    '.bar{height:10px;border-radius:5px;background:var(--line);margin:14px 0 6px;overflow:hidden}.bar i{display:block;height:100%;background:var(--bar)}label{display:block;padding:6px 0}' +
    '@media(max-width:560px){.checks td{display:block;width:auto!important;padding:2px 0;border:0}.checks tr{display:block;padding:8px 0;border-top:1px solid var(--line)}}@media print{body{background:#fff}section,details{break-inside:avoid}}';
  function table(rows) { return '<table>' + rows.map(function (x) { return '<tr><td>' + e(x[0]) + '</td><td>' + e(x[1]) + '</td></tr>'; }).join('') + '</table>'; }
  return '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>iPod diagnostics</title><style>' + css + '</style></head><body><main>' +
    '<h1>' + e(a.name) + '</h1><p>' + e(a.type) + ', checked ' + e(a.date) + '</p><p class="sum">' + e(summary(r)) + '</p><section class="checks"><table>' +
    r.checks.map(function (c) { return '<tr><td class="' + c.state.replace(' ', '') + '">' + c.state + '</td><td>' + e(c.name) + '</td><td>' + e(c.text) + '</td></tr>'; }).join('') + '</table></section>' +
    r.sections.map(function (s) {
      var openIt = /^(Battery|Storage|Crashes|What crashes most|Latest kernel panics)$/.test(s.title) ? ' open' : '';
      return '<details' + openIt + '><summary>' + e(s.title) + '</summary>' + (s.bar ? '<div class="bar"><i style="width:' + s.bar.pct + '%"></i></div><p>' + e(s.bar.text) + '</p>' : '') + table(s.rows) + '</details>';
    }).join('') +
    '<section><h2>Check by hand</h2><p>USB can\'t test these.</p>' + HAND.map(function (h) { return '<label><input type="checkbox"> ' + e(h) + '</label>'; }).join('') + '</section>' +
    '<p>' + (a.showIds ? 'This report shows full serial numbers and IDs. Be careful where you share it.' : 'Serial numbers and IDs are hidden here. The raw folder and syscfg.txt have the full ones, so share only this report.') + '</p></main></body></html>';
}
function run(v) {
  if (v[0] === 'list') {
    var out = cfgOutput(readFile(v[1]));
    return Object.keys(out).filter(function (k) { return /^0x/i.test(k); }).map(function (id) {
      var d = out[id] || {};
      return [id, d.deviceType || '?', d.UDID || '-', d.name || '(no name)'].map(function (s) { return String(s).replace(/[\t\n]/g, ' '); }).join('\t');
    }).join('\n');
  }
  var a = { dir: v[1], list: v[2], ecid: v[3], name: v[4], type: v[5], date: v[6], showIds: v[7] === '1', seconds: Number(v[8]), tools: v[9] === '1', crash: v[10], cfgutil: v[11] === '1' };
  if (/^syscfg/.test(v[0])) return syscfgText(a, v[0] === 'syscfg-full');
  var r = build(a);
  return (v[0] === 'html' ? html(a, r) : text(a, r)).replace(/[\w.+-]+(@|%40|%2540|\\+u0040|&#64;)[\w-]+(\.[\w-]+)+/gi, '[email hidden]');
}
if (!MAC) console.log(run(process.argv.slice(2)));
JS
js() { osascript -l JavaScript "$TMP/report.js" "$@"; }

# ---------- find the iPod ----------
step "Looking for the iPod (unlock it, and tap Trust if it asks)"
# Prints ECID, model, UDID and name for each device, like the cfgutil list.
list_with_tools() {
  local u
  for u in $(idevice_id -l 2>/dev/null | sort -u); do
    printf '%s\t%s\t%s\t%s\n' "$(peek "$u" UniqueChipID)" "$(peek "$u" ProductType)" "$u" "$(peek "$u" DeviceName)"
  done
}
peek() { ideviceinfo -s -u "$1" -k "$2" 2>/dev/null | head -1 | tr '\t' ' '; }

LINES=""
: >"$TMP/list.err"
for try in 1 2 3; do
  if [ -n "$CFGUTIL" ]; then
    limited 30 "$TMP/list.json" "$TMP/list.err" "$CFGUTIL" --format JSON list
    LINES=$(js list "$TMP/list.json")
  fi
  [ -z "$LINES" ] && [ "$TOOLS" -eq 1 ] && LINES=$(list_with_tools)
  [ -n "$LINES" ] && break
  [ "$try" -lt 3 ] && sleep 3
done
if [ -z "$LINES" ]; then
  grep -v '^objc\[' "$TMP/list.err" | head -5 >&2
  die "no device found. Try another cable or port, unlock the iPod, and approve the accessory prompt on the Mac."
fi

if [ "$ANY_DEVICE" -eq 1 ]; then MATCH=$LINES
else MATCH=$(printf '%s\n' "$LINES" | awk -F'\t' -v t="$WANTED" '$2 == t'); fi

if [ -z "$MATCH" ]; then
  printf 'Connected right now:\n' >&2
  printf '%s\n' "$LINES" | awk -F'\t' '{print "  " $4 " (" $2 ")"}' >&2
  die "none of these is a 5th gen iPod touch ($WANTED). Use -a to run on another model."
fi
[ "$(printf '%s\n' "$MATCH" | wc -l)" -eq 1 ] || die "more than one matching device is plugged in. Leave only one connected."

ECID=$(printf '%s' "$MATCH" | cut -f1)
TYPE=$(printf '%s' "$MATCH" | cut -f2)
UDID=$(printf '%s' "$MATCH" | cut -f3)
NAME=$(printf '%s' "$MATCH" | cut -f4)
step "Found $NAME ($TYPE)"

OUT="$OUT_ROOT/iPod-diags-$(date +%Y-%m-%d-%H%M%S)"
RAW="$OUT/raw"
mkdir -p "$RAW" || die "couldn't create $OUT"

# pull SECONDS FILE command...  saves the output, and any error, in the raw folder
pull() {
  local secs=$1 file=$2; shift 2
  limited "$secs" "$RAW/$file" "$TMP/err" "$@" || printf '%s: %s\n' "$file" "$(grep -v '^objc\[' "$TMP/err" | head -2 | tr '\n' ' ')" >>"$RAW/errors.txt"
  [ -s "$RAW/$file" ] || rm -f "$RAW/$file"
}

# ---------- collect ----------
HAVE_CFG=0
if [ -n "$CFGUTIL" ]; then
  HAVE_CFG=1
  step "Reading device info from Apple Configurator"
  pull 90 configurator.json "$CFGUTIL" --format JSON -e "$ECID" get all
fi

CRASH=skipped
: >"$TMP/crash-list"
[ "$UDID" != "-" ] || TOOLS=0
if [ "$TOOLS" -eq 1 ]; then
  # The Mac and the iPod have to trust each other first.
  tries=0
  until idevicepair -u "$UDID" validate >/dev/null 2>&1; do
    [ "$tries" -eq 0 ] && step "Unlock the iPod and tap Trust"
    [ "$tries" -lt 20 ] || { step "Still not trusted, so some details will be missing"; break; }
    idevicepair -u "$UDID" pair >/dev/null 2>&1
    tries=$((tries + 1)); sleep 3
  done

  step "Reading syscfg values"
  pull 20 syscfg-entry.plist     idevicediagnostics -u "$UDID" ioregentry AppleDiagnosticDataAccessReadOnly
  pull 60 device-tree.plist      idevicediagnostics -u "$UDID" ioreg IODeviceTree
  pull 90 io-registry.plist      idevicediagnostics -u "$UDID" ioreg IOService
  pull 20 gestalt.plist          idevicediagnostics -u "$UDID" mobilegestalt SysCfg SysCfgDict SerialNumber MLBSerialNumber ModelNumber RegionInfo RegulatoryModelNumber ConfigNumber WifiAddress BluetoothAddress EthernetMacAddress BatterySerialNumber RawPanelSerialNumber DeviceColor DeviceEnclosureColor DeviceCoverGlassColor SoftwareBehavior
  step "Reading hardware, storage and battery details"
  pull 20 device.plist           ideviceinfo -u "$UDID" -x
  pull 20 battery-level.plist    ideviceinfo -u "$UDID" -x -q com.apple.mobile.battery
  pull 20 storage.plist          ideviceinfo -u "$UDID" -x -q com.apple.disk_usage
  pull 20 battery-ioreg.plist    idevicediagnostics -u "$UDID" ioregentry AppleARMPMUCharger
  pull 20 battery-gasgauge.plist idevicediagnostics -u "$UDID" diagnostics GasGauge
  pull 20 nand.plist             idevicediagnostics -u "$UDID" diagnostics NAND

fi
if [ "$TOOLS" -eq 1 ] && [ "$SYSCFG_ONLY" -eq 0 ]; then
  step "Copying crash logs (the originals stay on the iPod)"
  mkdir -p "$OUT/crash-logs"
  CRASH=ok
  limited 180 "$TMP/crash.log" "$TMP/crash.err" idevicecrashreport -u "$UDID" -k "$OUT/crash-logs" || CRASH=partial
  find "$OUT/crash-logs" -type f >"$TMP/crash-list"
fi

if [ "$LOG_SECONDS" -gt 0 ] && [ "$SYSCFG_ONLY" -eq 0 ]; then
  step "Recording the live log for $LOG_SECONDS seconds (use the iPod now to trigger any problem)"
  if [ -n "$CFGUTIL" ]; then
    limited "$LOG_SECONDS" "$RAW/syslog.txt" "$TMP/syslog.err" "$CFGUTIL" -e "$ECID" syslog
  else
    limited "$LOG_SECONDS" "$RAW/syslog.txt" "$TMP/syslog.err" idevicesyslog -u "$UDID"
  fi
fi

# ---------- hide email addresses in every saved file ----------
find "$OUT" -type f | while IFS= read -r f; do
  # The second part catches encoded forms, such as name%40example.com
  if LC_ALL=C grep -qiE '@|%40|u0040|&#64;' "$f"; then
    LC_ALL=C sed -E 's/[A-Za-z0-9._+-]+(@|%40|%2540|\\+u0040|&#64;)[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/[email hidden]/g' "$f" >"$TMP/clean" && cat "$TMP/clean" >"$f"
  fi
done

# ---------- write the report ----------
step "Writing the report"
make_report() { js "$1" "$OUT" "$TMP/crash-list" "$ECID" "$NAME" "$TYPE" "$(date '+%B %e, %Y at %H:%M')" "$SHOW_IDS" "$LOG_SECONDS" "$TOOLS" "$CRASH" "$HAVE_CFG"; }
make_report syscfg-full >"$OUT/syscfg.txt"
make_report syscfg >"$TMP/syscfg-short.txt"
if [ "$SYSCFG_ONLY" -eq 1 ]; then
  printf '\n'; cat "$TMP/syscfg-short.txt"
  printf '\nSaved in: %s\n' "$OUT"
  exit 0
fi
make_report text >"$OUT/report.txt"
make_report html >"$OUT/report.html"
[ -s "$OUT/report.html" ] || die "couldn't build the report. The raw data is in $RAW"

printf '\n'
sed -n '1,/^BATTERY$/p' "$OUT/report.txt" | sed '$d'
cat "$TMP/syscfg-short.txt"
printf '\n'
[ "$TOOLS" -eq 1 ] || printf 'For battery health and crashes, run: brew install libimobiledevice\n'
[ "$OPEN_IT" -eq 1 ] && open "$OUT/report.html"
printf '\nSaved in: %s\n' "$OUT"
