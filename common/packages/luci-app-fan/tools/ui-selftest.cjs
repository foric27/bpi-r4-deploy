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
const rpcCalls = [];
let applyResponse = () => Promise.resolve({});
const document = { hidden: false, documentElement: {}, body: {}, removeEventListener() {} };
const sandbox = {
 document, window: { removeEventListener() {} }, console,
 _: s => s, E() {}, form: {}, uci: {}, L: {},
 rpc: {
  declare: definition => (...args) => {
   if (definition.method === 'apply') {
    rpcCalls.push(args);
    return applyResponse(...args);
   }
   return Promise.resolve({});
  }
 },
 view: { extend: value => value }, poll: { remove() { removed++; } },
 requestAnimationFrame(callback) { frames.set(++id, callback); return id; },
 cancelAnimationFrame(value) { frames.delete(value); }
};
const viewContext = vm.createContext(sandbox);
vm.runInContext('String.prototype.format = function() { let i = 0, args = arguments; return this.replace(/%[sd]/g, () => args[i++]); };', viewContext);
const view = vm.runInContext('(function(){' + source + '\n})()', viewContext);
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
assert.match(style, /\.lf-page \.lf-mode-group\{[^}]*display:flex[^}]*flex-wrap:wrap/, 'mode group wraps');
assert.match(style, /\.lf-page \.lf-mode-group>\.cbi-radio\{[^}]*flex:1 1 240px[^}]*min-width:0[^}]*height:auto[^}]*overflow:visible[^}]*white-space:normal/, 'mode cards grow to fit their text');
const modeCardRule = style.match(/\.lf-page \.lf-mode-group>\.cbi-radio\{([^}]*)\}/);
assert.ok(modeCardRule, 'mode card rule exists');
assert.ok(!/height:\d/.test(modeCardRule[1]), 'mode card has no fixed height');
assert.match(style, /\.lf-page \.lf-mode-group small\{[^}]*white-space:normal[^}]*overflow-wrap:anywhere[^}]*hyphens:auto/, 'card description wraps');
assert.match(style, /\.lf-page \.lf-settings\{[^}]*display:grid[^}]*gap:18px/, 'settings card is a grid');
assert.match(style, /\.lf-page \.lf-pwm-row\{[^}]*display:flex[^}]*align-items:center/, 'PWM slider and value share a row');
assert.match(style, /\.lf-page \.lf-apply\{[^}]*background:var\(--purple\)/, 'apply button is styled');
assert.match(style, /\.lf-page \.lf-pwm-row input\[type=range\]:disabled\{[^}]*cursor:not-allowed/, 'disabled slider is visibly disabled');
assert.match(style, /\.lf-page \.lf-number-input\{[^}]*max-width:220px/, 'max RPM input is styled');
assert.match(style, /\.lf-page \.lf-note\.lf-error\{color:#d14462\}/, 'error styling is opt-in for the note');
assert.match(style, /@media\(max-width:720px\)\{[^\n]*\.lf-page \.lf-mode-group>\.cbi-radio\{flex:1 1 100%/, 'mobile: one mode card per row');

/* ---------- Headless DOM: исполняем ui.Select.render() из дерева LuCI ---------- */
function FakeNode(tag, attrs, children) {
 this.tag = tag;
 this.attrs = attrs || {};
 this.childNodes = [];
 this.nodeType = 1;
 this.dataset = {};
 this.style = {};
 this.listeners = {};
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
   },
   toggle(name, force) {
    const enabled = force === undefined ? !this.contains(name) : !!force;
    if (enabled)
     this.add(name);
    else
     self.attrs.class = (self.attrs.class || '').split(/\s+/).filter(c => c && c !== name).join(' ');
    return enabled;
   }
  };
 }
});
FakeNode.prototype.addEventListener = function(type, handler) {
 (this.listeners[type] = this.listeners[type] || []).push(handler);
};
FakeNode.prototype.dispatch = function(type) {
 for (const handler of this.listeners[type] || [])
  handler.call(this, { type, target: this, currentTarget: this });
};
FakeNode.prototype.removeAttribute = function(name) { delete this.attrs[name]; };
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
Object.defineProperty(FakeNode.prototype, 'firstChild', {
 get() { return this.childNodes[0]; }
});
Object.defineProperty(FakeNode.prototype, 'textContent', {
 get() { return this.childNodes.map(node => node.textContent).join(''); },
 set(value) {
  this.childNodes = [];
  if (value !== '' && value != null)
   this.appendChild(String(value));
 }
});
Object.defineProperty(FakeNode.prototype, 'value', {
 get() { return this.attrs.value == null ? '' : String(this.attrs.value); },
 set(value) { this.attrs.value = String(value); }
});
Object.defineProperty(FakeNode.prototype, 'checked', {
 get() { return 'checked' in this.attrs; },
 set(value) {
  if (value)
   this.attrs.checked = '';
  else
   delete this.attrs.checked;
 }
});
Object.defineProperty(FakeNode.prototype, 'disabled', {
 get() { return 'disabled' in this.attrs; },
 set(value) {
  if (value)
   this.attrs.disabled = '';
  else
   delete this.attrs.disabled;
 }
});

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
 frame.classList.add('lf-mode-group'); /* как .lf-mode-group в buildSettings() в fan.js */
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
 tach_available: false, tach_rpm: '', rpm: '1506', rpm_source: 'estimated',
 rpm_estimated: true, max_rpm: 3000, zone_temp: 48.6, zone_max_trip: 120.0,
 thermal_policy: 'step_wise', cooling_state: 1, cooling_max: 3
};

view.updateStatus(kernelStatus);
assert.equal(view.badge.lastChild.textContent, 'Kernel control');
assert.equal(view.badge.dataset.state, 'running');
assert.equal(view.cpu.textContent, '48.6');
assert.equal(view.pwm.textContent, '50');
assert.equal(view.rpm.textContent, '≈1506', 'no tach: estimated RPM with ≈ prefix');
assert.equal(view.rpmLabel.textContent, 'RPM', 'RPM unit label');
assert.match(view.rpm['aria-label'], /Estimated from PWM duty/);
assert.equal(view.mode.textContent, 'Kernel control');
assert.equal(view.modeDetail.textContent, 'step_wise · 1/3');
assert.match(view.note.textContent, /No tachometer input/);
assert.match(view.note.textContent, /estimated from PWM duty/);
assert.match(view.note.textContent, /maximum 3000 rpm/);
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

view.updateStatus({ ...kernelStatus, tach_available: true, tach_rpm: '1800', rpm: '1800', rpm_source: 'measured', rpm_estimated: false });
assert.equal(view.rpm.textContent, '1800');
assert.equal(view.rpmLabel.textContent, 'RPM', 'with tach: unit label stays RPM');
assert.match(view.rpm['aria-label'], /Measured speed/);
assert.ok(!/tachometer/.test(view.note.textContent));

view.updateStatus({ ...kernelStatus, pwm_percent: 0, rpm: '0' });
assert.equal(view.animation.state, 'paused');
assert.equal(view.rpm.textContent, '≈0');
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
assert.equal(view.note.textContent, 'No tachometer input — RPM is estimated from PWM duty (maximum 3000 rpm).');
assert.equal(view.note.className, 'lf-note lf-muted');
assert.equal(view.animation.state, 'running');

/* ---------- Контролы без CBI: свои DOM-узлы и кнопка «Применить» ---------- */
sandbox.E = E;
view.buildSettings();
assert.equal(view.modeCards.length, 2, 'two mode cards');
assert.equal(view.modeInputs.length, 2, 'two mode inputs');
assert.ok(view.modeCards[0].classList.contains('cbi-radio'));
assert.equal(view.modeInputs[0].checked, true, 'monitor is preselected');
assert.equal(view.modeInputs[1].checked, false);
assert.equal(view.pwmInput.disabled, true, 'monitor: PWM slider disabled');
assert.match(view.pwmHint.textContent, /kernel thermal governor/);
assert.equal(view.applyButton.textContent, 'Apply');
assert.ok(view.applyButton.classList.contains('lf-apply'));
assert.equal(view.pwmOutput.textContent, '50%');
assert.equal(view.maxRpmInput.value, '3000', 'max RPM field defaults to 3000');
assert.equal(view.rpmPreview.textContent, '', 'no RPM preview in monitor mode');

view.modeInputs[0].checked = false;
view.modeInputs[1].checked = true;
view.modeInputs[1].dispatch('change');
assert.equal(view.pwmInput.disabled, false, 'manual: PWM slider enabled');
assert.match(view.pwmHint.textContent, /0 stops the fan/);
assert.equal(view.rpmPreview.textContent, 'Estimated fan speed: ≈ 1506 rpm');

view.pwmInput.value = '80';
view.pwmInput.dispatch('input');
assert.equal(view.pwmOutput.textContent, '80%');
assert.equal(view.rpmPreview.textContent, 'Estimated fan speed: ≈ 2400 rpm');
view.maxRpmInput.value = '4000';
view.maxRpmInput.dispatch('input');
assert.equal(view.rpmPreview.textContent, 'Estimated fan speed: ≈ 3200 rpm');
assert.equal(view.dirty, true);

(async () => {
 applyResponse = () => Promise.resolve({ ...kernelStatus, ok: true, mode: 'manual', manual_pwm: 80, max_rpm: 4000, rpm: '3200' });
 const applied = view.applySettings();
 assert.deepEqual(rpcCalls[rpcCalls.length - 1], ['manual', 80, 4000], 'apply gets mode, pwm and max_rpm');
 assert.equal(view.applyButton.disabled, true, 'button is disabled while applying');
 await applied;
 assert.equal(view.applyNote.textContent, 'Settings applied.');
 assert.equal(view.applyNote.className, 'lf-apply-note lf-success');
 assert.equal(view.applyButton.disabled, false);
 assert.equal(view.pwmInput.value, '80');
 assert.equal(view.pwmInput.disabled, false);
 assert.equal(view.maxRpmInput.value, '4000');

 applyResponse = () => Promise.resolve({ ok: false, error: 'pwm must be an integer between 0 and 100' });
 view.pwmInput.value = '150';
 await view.applySettings();
 assert.deepEqual(rpcCalls[rpcCalls.length - 1], ['manual', 100, 4000], 'slider value is clamped');
 assert.match(view.applyNote.textContent, /Apply failed: pwm must be/);
 assert.equal(view.applyNote.className, 'lf-apply-note lf-error');

 applyResponse = () => Promise.reject({ message: 'ubus timeout' });
 await view.applySettings();
 assert.match(view.applyNote.textContent, /ubus timeout/);
 assert.equal(view.applyNote.className, 'lf-apply-note lf-error');

 view.poller = () => {}; const animation = view.animation; view.cleanup();
 assert.equal(removed, 1);
 assert.equal(animation.state, 'cancelled');
 assert.equal(view.animation, null);
 assert(view.disposed);

 console.log('PASS CSS: settings card, wrapping mode cards, disabled slider, apply button');
 console.log(domReport);
 console.log('PASS fan monitor/manual states, tach fallback (estimated RPM), note severity, failure recovery and cleanup');
 console.log('PASS UI controls without CBI: mode cards, PWM slider, apply RPC (success/backend error/ubus error)');
})();
