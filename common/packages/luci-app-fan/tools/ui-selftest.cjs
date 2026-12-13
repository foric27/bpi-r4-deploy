'use strict';
/*
 * Проверка логики страницы fan.js без браузера и LuCI.
 * Строки не переводятся: `_()` возвращает msgid, поэтому проверки английские.
 *
 * Дополнительно тест исполняет настоящий ui.Select.render() из закреплённого
 * дерева LuCI (openwrt/feeds/luci/.../ui.js) на минимальном DOM и печатает
 * фактическую структуру блока режимов — чтобы селекторы CSS проверялись по
 * реальной разметке, а не по догадке. Если дерева openwrt нет, этот блок
 * пропускается: остальные проверки работают без него.
 */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../htdocs/luci-static/resources/view/fan.js'), 'utf8');
const frames = new Map();
let id = 0, removed = 0;
const document = { hidden: false, documentElement: {}, body: {}, removeEventListener() {} };
const sandbox = {
 document, window: { removeEventListener() {} }, console,
 _: s => s, E() {}, form: {}, uci: {}, L: {},
 rpc: { declare: () => () => Promise.resolve({}) },
 view: { extend: value => value }, poll: { remove() { removed++; } },
 requestAnimationFrame(callback) { frames.set(++id, callback); return id; },
 cancelAnimationFrame(value) { frames.delete(value); }
};
const view = vm.runInNewContext('(function(){' + source + '\n})()', sandbox);
view.disposed = false;
view.root = { isConnected: true };
view.motion = { matches: false, removeEventListener() {} };
view.rate = 1;
view.animation = {
 state: 'paused', updates: 0,
 play() { this.state = 'running'; }, pause() { this.state = 'paused'; },
 updatePlaybackRate(rate) { this.rate = rate; this.updates++; }, cancel() { this.state = 'cancelled'; }
};
for (const key of ['device', 'note', 'cpu', 'pwm', 'rpm', 'rpmLabel', 'mode', 'modeDetail'])
 view[key] = { textContent: '', className: '', setAttribute(key, value) { this[key] = value; } };
view.badge = { dataset: {}, lastChild: { textContent: '' } };
view.progress = Object.fromEntries(['cpu', 'pwm'].map(key => [key, {
 dataset: {}, firstChild: { style: {} },
 setAttribute(key, value) { this[key] = value; }, removeAttribute(key) { delete this[key]; }
}]));

/* ---------- CSS: раскладка блока режимов и описаний ---------- */
const styleStart = source.indexOf('var style = `') + 'var style = `'.length;
const style = source.slice(styleStart, source.indexOf('`;', styleStart));
const modeCss = style.split('\n')
 .filter(line => /\[data-name=mode\]|\.lf-mode-group/.test(line))
 .join('\n');

assert.ok(!/font-size:0(?:[;!}]|$)/.test(style), 'no font-size:0 in page CSS');
assert.ok(!/repeat\(3/.test(modeCss), 'mode block has no hard three-column grid');
assert.match(style, /\.lf-page \.cbi-section-node\{[^}]*display:flex[^}]*flex-direction:column/, 'settings are a single-column flex flow');
assert.match(style, /\.lf-page \.lf-mode-group\{[^}]*display:flex[^}]*flex-wrap:wrap/, 'mode group wraps');
assert.ok(!/\.lf-page \.cbi-section-node\{[^}]*grid-template-columns/.test(style), 'settings are no longer a grid');
assert.match(style, /\.lf-page \.lf-mode-group>\.cbi-radio\{[^}]*flex:1 1 240px[^}]*min-width:0[^}]*height:auto[^}]*overflow:visible[^}]*white-space:normal/, 'mode cards grow to fit their text');
const modeCardRule = style.match(/\.lf-page \.lf-mode-group>\.cbi-radio\{([^}]*)\}/);
assert.ok(modeCardRule, 'mode card rule exists');
assert.ok(!/height:\d/.test(modeCardRule[1]), 'mode card has no fixed height');
assert.match(style, /\.lf-page \.lf-mode-group small\{[^}]*white-space:normal[^}]*overflow-wrap:anywhere[^}]*hyphens:auto/, 'card description wraps');
assert.match(style, /\.lf-page \.cbi-value-description\{[^}]*clear:both[^}]*white-space:normal[^}]*overflow-wrap:anywhere/, 'field description cannot overlap the next row');
assert.match(style, /\.lf-page \.lf-note\.lf-error\{color:#d14462\}/, 'error styling is opt-in for the note');
assert.match(style, /@media\(max-width:720px\)\{[^\n]*\.lf-page \.lf-mode-group>\.cbi-radio\{flex:1 1 100%/, 'mobile: one mode card per row');

/* ---------- Headless DOM: исполняем ui.Select.render() из дерева LuCI ---------- */
function FakeNode(tag, attrs, children) {
 this.tag = tag;
 this.attrs = attrs || {};
 this.childNodes = [];
 this.nodeType = 1;
 for (const child of [].concat(children || []))
  this.appendChild(child);
}
FakeNode.prototype.appendChild = function(child) {
 if (child == null)
  return child;
 if (typeof child === 'string')
  child = { nodeType: 3, textContent: child };
 if (Array.isArray(child)) {
  for (const item of child)
   this.appendChild(item);
  return child;
 }
 this.childNodes.push(child);
 return child;
};
Object.defineProperty(FakeNode.prototype, 'lastChild', {
 get() { return this.childNodes[this.childNodes.length - 1]; }
});
FakeNode.prototype.setAttribute = function(name, value) { this.attrs[name] = value; };
FakeNode.prototype.getAttribute = function(name) { return this.attrs[name]; };
Object.defineProperty(FakeNode.prototype, 'classList', {
 get() {
  const self = this;
  return {
   add(name) {
    const list = (self.attrs.class || '').split(/\s+/).filter(Boolean);
    if (!list.includes(name))
     list.push(name);
    self.attrs.class = list.join(' ');
   },
   contains(name) {
    return (self.attrs.class || '').split(/\s+/).includes(name);
   }
  };
 }
});
FakeNode.prototype.cloneNode = function() {
 const copy = new FakeNode(this.tag, { ...this.attrs });
 return copy;
};
FakeNode.prototype.querySelectorAll = function(selector) {
 const out = [], className = selector.startsWith('.') ? selector.slice(1) : null;
 const walk = node => {
  if (!node || node.nodeType !== 1)
   return;
  if (className && node.classList.contains(className))
   out.push(node);
  for (const child of node.childNodes || [])
   walk(child);
 };
 for (const child of this.childNodes)
  walk(child);
 return out;
};

function E(tag, attrs, children) { return new FakeNode(tag, attrs, children); }

function describeNode(node, depth = 0) {
 const pad = '  '.repeat(depth);
 if (node.nodeType === 3)
  return pad + '#text ' + JSON.stringify(node.textContent);
 const classes = (node.attrs.class || '').split(/\s+/).filter(Boolean);
 let line = pad + node.tag + (node.attrs.id ? '#' + node.attrs.id : '') + classes.map(c => '.' + c).join('');
 if (node.attrs.type)
  line += '[type=' + node.attrs.type + ']';
 if (node.attrs.value)
  line += '[value=' + node.attrs.value + ']';
 const children = (node.childNodes || []).filter(n => n.nodeType !== 3 || n.textContent.trim() !== '');
 return children.length ? line + '\n' + children.map(n => describeNode(n, depth + 1)).join('\n') : line;
}

function renderModeGroup() {
 const luciUi = path.join(__dirname, '../../../../openwrt/feeds/luci/modules/luci-base/htdocs/luci-static/resources/ui.js');
 if (!fs.existsSync(luciUi))
  return null;
 const uiSource = fs.readFileSync(luciUi, 'utf8');
 const selectStart = uiSource.indexOf('const UISelect = UIElement.extend');
 const start = uiSource.indexOf('\trender() {\n\t\tconst frameEl', selectStart);
 const end = uiSource.indexOf('\treturn this.bind(frameEl);', start);
 assert.ok(start >= 0 && end > start, 'ui.Select.render() found in pinned LuCI');
 const body = uiSource.slice(start + '\trender() {'.length, end + '\treturn this.bind(frameEl);'.length);
 const domSandbox = {
  E, L: {}, _: s => s,
  document: {
   createTextNode: text => ({
    nodeType: 3, textContent: text,
    cloneNode() { return { nodeType: 3, textContent: this.textContent }; }
   })
  }
 };
 const domContext = vm.createContext(domSandbox);
 vm.runInContext('String.prototype.format = function() { let i = 0, args = arguments; return this.replace(/%[sd]/g, () => args[i++]); };', domContext);
 const render = vm.runInContext('(function(){' + body + '\n})', domContext);
 const choice = (title, description) => E('span', {}, [E('strong', {}, title), E('small', {}, description)]);
 const context = {
  options: { id: 'cbi-luci-fan-cfg-mode', widget: 'radio', orientation: 'horizontal' },
  values: ['monitor'],
  choices: {
   monitor: choice('Kernel control', 'Read-only telemetry; the kernel thermal governor controls the fan.'),
   manual: choice('Manual', 'Write PWM directly; may conflict with the kernel governor.')
  },
  bind(node) { return node; }
 };
 const frame = render.call(context);
 frame.classList.add('lf-mode-group'); /* как в renderWidget() в fan.js */
 return frame;
}

const modeGroup = renderModeGroup();
let domReport = 'DOM mode group: skipped (no openwrt tree)';
if (modeGroup) {
 const cards = modeGroup.childNodes.filter(node => node.nodeType === 1);
 assert.ok(modeGroup.classList.contains('lf-mode-group'), 'widget frame gets .lf-mode-group');
 assert.equal(cards.length, 2, 'two mode cards');
 for (const card of cards) {
  assert.equal(card.tag, 'span');
  assert.ok(card.classList.contains('cbi-radio'), 'card is span.cbi-radio');
  const parts = card.childNodes.filter(node => node.nodeType === 1);
  assert.deepEqual(parts.map(node => node.tag), ['input', 'label', 'span'], 'card children: input, label, span');
  assert.equal(parts[0].attrs.class, 'cbi-input-radio');
  assert.equal(parts[0].attrs.type, 'radio');
 }
 domReport = 'DOM mode group (ui.Select.render from pinned LuCI):\n' + describeNode(modeGroup);
}

/* ---------- Состояния страницы ---------- */
const kernelStatus = {
 supported: true, pwm_supported: true, thermal_supported: true,
 mode: 'monitor', pwm_percent: 50, pwm_raw: '128', pwm_writable: true,
 tach_available: false, tach_rpm: '', zone_temp: 48.6, zone_max_trip: 120.0,
 thermal_policy: 'step_wise', cooling_state: 1, cooling_max: 3
};

view.updateStatus(kernelStatus);
assert.equal(view.badge.lastChild.textContent, 'Kernel control');
assert.equal(view.badge.dataset.state, 'running');
assert.equal(view.cpu.textContent, '48.6');
assert.equal(view.pwm.textContent, '50');
assert.equal(view.rpm.textContent, '50%', 'no tach: PWM duty is shown instead of a dash');
assert.equal(view.rpmLabel.textContent, 'PWM', 'no tach: unit label is PWM');
assert.match(view.rpm['aria-label'], /PWM duty/);
assert.equal(view.mode.textContent, 'Kernel control');
assert.equal(view.modeDetail.textContent, 'step_wise · 1/3');
assert.match(view.note.textContent, /No tachometer input/);
assert.match(view.note.textContent, /PWM duty is shown/);
assert.equal(view.note.className, 'lf-note lf-muted', 'tach note is informational, not an error');
assert.equal(view.progress.cpu.firstChild.style.width, '40.5%');
assert.equal(view.progress.pwm.firstChild.style.width, '50%');
assert.equal(view.animation.state, 'running');

view.updateStatus({ ...kernelStatus, mode: 'manual', pwm_writable: false });
assert.equal(view.badge.lastChild.textContent, 'Manual');
assert.match(view.note.textContent, /requires write access/);
assert.equal(view.note.className, 'lf-note lf-muted');
view.updateStatus({ ...kernelStatus, mode: 'manual', pwm_writable: true });
assert.match(view.note.textContent, /may conflict with the kernel thermal governor/);
assert.equal(view.note.className, 'lf-note lf-muted');

view.updateStatus({ ...kernelStatus, tach_available: true, tach_rpm: '1800' });
assert.equal(view.rpm.textContent, '1800');
assert.equal(view.rpmLabel.textContent, 'RPM', 'with tach: unit label stays RPM');
assert.match(view.rpm['aria-label'], /Measured speed/);
assert.ok(!/tachometer/.test(view.note.textContent));

view.updateStatus({ ...kernelStatus, pwm_percent: 0 });
assert.equal(view.animation.state, 'paused');
assert.equal(view.rpm.textContent, '0%');
assert.equal(view.progress.pwm.firstChild.style.width, '0%');

view.updateStatus({ ...kernelStatus, supported: false, pwm_supported: false, thermal_supported: false });
assert.equal(view.badge.lastChild.textContent, 'Unsupported device');
assert.equal(view.mode.textContent, '—');
assert.equal(view.modeDetail.textContent, '—');
assert.equal(view.note.className, 'lf-note lf-error', 'missing pwm-hwmon is an error');
assert.equal(view.animation.state, 'paused');

view.updateStatus({}, true);
assert.equal(view.badge.lastChild.textContent, 'Status unavailable');
assert.equal(view.cpu.textContent, '—');
assert.equal(view.rpm.textContent, '—', 'failed read shows no invented duty');
assert.equal(view.note.className, 'lf-note lf-error', 'failed read is an error');
assert.match(view.note.textContent, /Retrying automatically/);
assert.equal(view.progress.cpu.firstChild.style.width, '0%');

view.updateStatus(kernelStatus);
assert.equal(view.note.textContent, 'No tachometer input — PWM duty is shown.');
assert.equal(view.note.className, 'lf-note lf-muted');
assert.equal(view.animation.state, 'running');

view.poller = () => {}; const animation = view.animation; view.cleanup();
assert.equal(removed, 1);
assert.equal(animation.state, 'cancelled');
assert.equal(view.animation, null);
assert(view.disposed);

console.log('PASS CSS: single-column settings, wrapping mode cards, no fixed height, neutral note');
console.log(domReport);
console.log('PASS fan monitor/manual states, tach fallback (PWM), note severity, failure recovery and cleanup');
