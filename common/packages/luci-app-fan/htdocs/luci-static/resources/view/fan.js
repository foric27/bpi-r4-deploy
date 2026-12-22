'use strict';
'require view';
'require poll';
'require rpc';

var callGetStatus = rpc.declare({ object: 'luci.fan', method: 'getStatus', expect: { '': {} } });
var callApply = rpc.declare({ object: 'luci.fan', method: 'apply', params: ['mode', 'pwm', 'max_rpm'], expect: { '': {} } });

function number(value) { if (value == null || value === '') return null; value = Number(value); return isFinite(value) ? value : null; }
function yes(value) { return value === true || value === 1 || value === '1'; }
function modeLabel(mode) { return mode === 'manual' ? _('Manual') : _('Kernel control'); }
function temperature(value) { var n = number(value); return n == null ? '—' : n.toFixed(1); }
function percent(value) { var n = number(value); return n == null ? '—' : String(Math.round(n)); }
function translatedError(error, fallback) {
 var message = error;
 if (message && typeof message === 'object') message = message.message || message.error || '';
 if (typeof message !== 'string' || message === '') return fallback || _('unknown error');
 return _(message);
}
function kernelDetail(status) {
 var parts = [];
 if (status.thermal_policy) parts.push(status.thermal_policy);
 var state = number(status.cooling_state), max = number(status.cooling_max);
 if (state != null && max != null) parts.push(state + '/' + max);
 return parts.length ? parts.join(' · ') : '—';
}

var style = `
.lf-page{--surface:#fff;--soft:#f7f9fb;--line:#e3e7ee;--muted:#6c7689;--purple:#4c3e87;--green:#16814b;--blue:#2463c5;--teal:#087d86;--blade-start:#b4bcca;--blade-end:#e8ecf2;color:#283044;max-width:1120px;width:100%;margin:32px auto;display:grid;gap:16px;font-family:inherit;font-size:14px;line-height:1.5}
.lf-page.lf-dark{color:#e8edf7;--surface:#232628;--soft:#282d30;--line:#3a4145;--muted:#b7c0c8;--purple:#a18be4;--green:#47d68b;--blue:#87b8ff;--teal:#75d5d7;--blade-start:#626b7e;--blade-end:#adb5c3}
.lf-page *{box-sizing:border-box}.lf-page .lf-heading{display:flex;align-items:center;gap:12px;margin:0 0 16px}.lf-page .lf-heading h2{all:unset;display:block;font-family:inherit;font-size:25px;font-weight:650;line-height:1.3;color:inherit}.lf-page .lf-header{padding:20px;border:1px solid var(--line);border-radius:20px;background:linear-gradient(120deg,color-mix(in srgb,var(--purple) 7%,var(--surface)),var(--surface) 65%)}.lf-page .lf-icon{width:42px;height:42px;flex-shrink:0;display:grid;place-items:center;border-radius:13px;background:color-mix(in srgb,var(--purple) 10%,var(--surface));border:1px solid color-mix(in srgb,var(--purple) 15%,var(--line));color:var(--purple)}.lf-page .lf-icon svg{width:30px;height:30px}
.lf-page .lf-card{background:var(--surface);border:1px solid var(--line);border-radius:20px;padding:22px}.lf-page .lf-status{display:flex;align-items:center;gap:12px}.lf-page .lf-chip{display:inline-flex;align-items:center;gap:8px;border-radius:999px;padding:5px 12px;font-weight:600;color:var(--green);background:color-mix(in srgb,var(--green) 9%,transparent);white-space:nowrap}.lf-page .lf-chip i{height:8px;width:8px;background:currentColor;border-radius:50%}.lf-page .lf-tag{border-radius:999px;padding:4px 10px;border:1px solid var(--line);font-size:12px;background:var(--soft)}.lf-page .lf-muted{font-size:12px;color:var(--muted)}.lf-page .lf-status .lf-muted{margin-left:auto}
.lf-page .lf-live{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:16px;align-items:stretch}.lf-page .lf-fan-unit,.lf-page .lf-metric{position:relative;height:208px;background:var(--soft);border-radius:15px;padding:20px;min-width:0;display:flex;flex-direction:column;justify-content:center}.lf-page .lf-fan-unit{text-align:center;align-items:center}.lf-page .lf-fan-stage{position:relative;width:150px;height:150px;flex-shrink:0;display:block}.lf-page .lf-fan{width:100%;height:100%;display:block}.lf-page .lf-housing{fill:var(--soft);stroke:var(--line);stroke-width:1.5}.lf-page .lf-rotor{transform-origin:120px 120px}.lf-page .lf-label{font-size:13px;color:var(--muted)}.lf-page .lf-number,.lf-page .lf-fan-value{font-weight:700;font-variant-numeric:tabular-nums;white-space:nowrap}.lf-page .lf-number{font-size:28px;line-height:1.4;margin:9px 0 3px}.lf-page .lf-fan-value{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);margin:0;width:68px;height:68px;border-radius:50%;background:var(--surface);border:1px solid var(--line);display:flex;flex-direction:column;justify-content:center;align-items:center;color:var(--teal);font-size:19px;line-height:1.2;letter-spacing:-.5px}.lf-page .lf-fan-value small{font-size:14px;font-weight:500;letter-spacing:.5px;margin-top:3px;color:var(--muted)}.lf-page .lf-progress{position:absolute;bottom:12px;left:20px;right:20px;height:4px;border-radius:999px;background:var(--line);overflow:hidden}.lf-page .lf-progress-fill{display:block;height:100%;border-radius:inherit;background:var(--teal)}.lf-page .lf-progress-cpu .lf-progress-fill{background:var(--blue)}.lf-page .lf-progress-pwm .lf-progress-fill{background:var(--purple)}.lf-page .lf-progress[data-warning=true] .lf-progress-fill{background:#dc9132}.lf-page .lf-number small{font-size:14px;font-weight:500}.lf-page .lf-blue{color:var(--blue)}.lf-page .lf-purple{color:var(--purple)}.lf-page .lf-green{color:var(--green)}.lf-page :focus-visible{outline:2px solid var(--purple);outline-offset:3px}
@media(max-width:720px){.lf-page{margin:28px auto}.lf-page .lf-header{padding:16px}.lf-page .lf-heading{margin-bottom:14px}.lf-page .lf-heading h2{font-size:23px}.lf-page .lf-card{padding:16px}.lf-page .lf-live{grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.lf-page .lf-fan-unit,.lf-page .lf-metric{height:160px;padding:14px}.lf-page .lf-fan-stage{width:106px;height:106px}.lf-page .lf-fan-value{width:52px;height:52px;font-size:15px}.lf-page .lf-fan-value small{font-size:8px;margin-top:2px}.lf-page .lf-progress{left:14px;right:14px}.lf-page .lf-number{font-size:25px}.lf-page .lf-number small{font-size:12px}.lf-page .lf-label{font-size:12px}.lf-page .lf-status{gap:9px;flex-wrap:wrap}.lf-page .lf-status .lf-muted{font-size:11px}}
@media(prefers-reduced-motion:reduce){.lf-page *{transition:none!important}}
.lf-page .lf-settings{display:grid;gap:18px}.lf-page .lf-settings-title{margin:0;font-size:18px;font-weight:650;color:inherit}.lf-page .lf-field{display:grid;gap:9px;min-width:0}.lf-page .lf-field-title{display:block;margin:0;font-size:14px;font-weight:600;color:inherit}.lf-page .lf-pwm-row{display:flex;align-items:center;gap:14px;min-width:0}.lf-page .lf-pwm-row input[type=range]{flex:1 1 auto;min-width:0;width:auto}.lf-page .lf-pwm-row output{flex:0 0 auto;min-width:3.2em;text-align:right}.lf-page .lf-hint{margin:0;font-size:12px;line-height:1.45;color:var(--muted);white-space:normal;overflow-wrap:anywhere}.lf-page .lf-actions{display:flex;flex-wrap:wrap;align-items:center;gap:12px}.lf-page .lf-apply{border:0;border-radius:11px;padding:11px 22px;font:inherit;font-weight:650;color:#fff;background:var(--purple);cursor:pointer}.lf-page .lf-apply:hover{filter:brightness(1.06)}.lf-page .lf-apply:disabled{opacity:.6;cursor:default}.lf-page .lf-apply-note{margin:0;font-size:12px;line-height:1.45}.lf-page .lf-apply-note:empty{display:none}.lf-page .lf-apply-note.lf-success{color:var(--green)}.lf-page .lf-apply-note.lf-error{color:#d14462}
.lf-page input[type=range]{accent-color:var(--purple);width:100%}.lf-page .lf-pwm-row input[type=range]:disabled{opacity:.5;cursor:not-allowed}.lf-page .range-value{font-weight:600;color:var(--purple)}
.lf-page .lf-number-input{box-sizing:border-box;width:100%;max-width:220px;min-height:44px;font:inherit;font-size:16px;color:inherit;background:var(--soft);border:1px solid var(--line);border-radius:11px;padding:10px 13px}
.lf-page .lf-mode-group{display:flex;flex-wrap:wrap;align-items:stretch;gap:10px;font-size:14px}.lf-page .lf-mode-group>.cbi-radio{position:relative;display:block!important;flex:1 1 240px;min-width:0;height:auto;overflow:visible;white-space:normal;border:1px solid var(--line);border-radius:16px;background:var(--soft);padding:13px 15px;font-size:14px}.lf-page .lf-mode-group>.cbi-radio:has(input:checked){border-color:var(--purple);color:var(--purple)}.lf-page .lf-mode-group>.cbi-radio>input{position:absolute;inset:0;width:100%;height:100%;opacity:0;cursor:pointer;margin:0}.lf-page .lf-mode-group>.cbi-radio>label{display:none}.lf-page .lf-mode-group>.cbi-radio>span{display:block;pointer-events:none;white-space:normal;overflow-wrap:anywhere}.lf-page .lf-mode-group small{display:block;margin-top:3px;font-size:12px;line-height:1.45;color:var(--muted);white-space:normal;overflow-wrap:anywhere;hyphens:auto}.lf-page .lf-mode-group>.cbi-radio:focus-within{outline:2px solid var(--purple);outline-offset:3px}
.lf-page .lf-chip[data-state=running]{min-width:120px;justify-content:center;padding:6px 20px;color:inherit;background:var(--line)}.lf-page .lf-chip[data-state=running] i{display:none}.lf-page .lf-chip[data-state=running][data-heat=cool]{background:#a5e1b8;color:#173b24}.lf-page .lf-chip[data-state=running][data-heat=warm]{background:#ffcd75;color:#493000}.lf-page .lf-chip[data-state=running][data-heat=hot]{background:#f59ca7;color:#541b27}.lf-page .lf-chip[data-state=stopped]{color:var(--muted)}.lf-page .lf-chip[data-state=error]{color:#d14462}.lf-page .lf-note{margin:0;padding:0 2px;font-size:12px;line-height:1.45;color:var(--muted)}.lf-page .lf-note.lf-error{color:#d14462}.lf-page .lf-note:empty{display:none}
#maincontent:has(.lf-page) .cbi-page-actions .cbi-button{border-radius:999px;min-height:44px;padding:10px .75rem}#maincontent:has(.lf-page) .cbi-page-actions .cbi-button-apply,#maincontent:has(.lf-page) .cbi-page-actions .cbi-button-save{background:#4c3e87!important;border-color:#4c3e87!important;color:#fff!important}
#maincontent:has(.lf-page) .cbi-page-actions{display:flex!important;flex-wrap:wrap;justify-content:flex-end;gap:10px;box-sizing:border-box;width:100%;max-width:1120px;margin-left:auto;margin-right:auto}#maincontent:has(.lf-page) .cbi-page-actions>.cbi-button{box-sizing:border-box;flex:0 0 auto;width:auto!important;min-width:max-content;white-space:nowrap;margin:0!important}#maincontent:has(.lf-page) .cbi-page-actions .cbi-button-reset{background:#f7f9fb!important;border:1px solid #e3e7ee!important;color:#283044!important}#maincontent:has(.lf-page.lf-dark) .cbi-page-actions .cbi-button-reset{background:#282d30!important;border-color:#3a4145!important;color:#e8edf7!important}
#maincontent:has(.lf-page) .cbi-page-actions>.cbi-dropdown{padding:0!important}#maincontent:has(.lf-page) .cbi-page-actions>.cbi-dropdown>ul:not(.dropdown){flex:0 0 auto;width:auto;min-width:max-content;margin:0;padding:0 14px;text-align:center;white-space:nowrap}#maincontent:has(.lf-page) .cbi-page-actions>.cbi-dropdown>ul:not(.dropdown)>li{white-space:nowrap}#maincontent:has(.lf-page) .cbi-page-actions>.cbi-dropdown>.open{flex-shrink:0;width:28px;height:42px;padding:0}
@media(max-width:720px){.lf-page .lf-settings{gap:14px}.lf-page .lf-mode-group{gap:6px}.lf-page .lf-mode-group>.cbi-radio{flex:1 1 100%;padding:11px 13px}}

.lf-page .lf-curve{width:100%;margin-top:14px;font-size:11px;color:var(--muted)}.lf-page .lf-curve[hidden],.lf-page .lf-curve-marker[hidden]{display:none!important}.lf-page .lf-curve-track{height:5px;border-radius:999px;background:linear-gradient(90deg,#80bd9b,#efbc76,#f59168);position:relative;margin:8px 0 10px}.lf-page .lf-curve-marker{position:absolute;top:-3px;width:3px;height:11px;transform:translateX(-50%);background:var(--surface);border:1px solid var(--purple);border-radius:2px}.lf-page .lf-curve-values{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:4px}.lf-page .lf-curve-values b{display:block;font-weight:600;font-size:12px;white-space:nowrap}
@media(max-width:720px){.lf-page .lf-curve{font-size:9px;margin-top:7px}.lf-page .lf-curve-track{margin:6px 0 7px}.lf-page .lf-curve-values{gap:2px}.lf-page .lf-curve-values b{font-size:10px}}
`;

function fanIcon() {
 var blades = '';
 for (var i = 0; i < 7; i++) blades += '<path transform="rotate(' + (i * 360 / 7) + ')" d="M-9-19C-21-37-31-67-15-89C-4-104 22-103 39-91C58-77 64-53 47-34C33-19 9-13-9-19Z"/>';
 var node = E('div');
 node.innerHTML = '<svg class="lf-fan" viewBox="0 0 240 240" aria-hidden="true"><defs><linearGradient id="lf-fan-blade" x1="0" y1="0" x2="1" y2="1"><stop stop-color="var(--blade-start)"/><stop offset="1" stop-color="var(--blade-end)"/></linearGradient></defs><rect class="lf-housing" x="5" y="5" width="230" height="230" rx="29"/><circle cx="120" cy="120" r="104" fill="none" stroke="var(--line)" stroke-width="1"/><g fill="var(--muted)" opacity=".35"><circle cx="24" cy="24" r="2.5"/><circle cx="216" cy="24" r="2.5"/><circle cx="24" cy="216" r="2.5"/><circle cx="216" cy="216" r="2.5"/></g><g class="lf-rotor"><g transform="translate(120 120)" fill="url(#lf-fan-blade)" stroke="var(--blade-start)" stroke-width=".8">' + blades + '</g></g></svg>';
 return node.firstElementChild;
}
function headingIcon() {
 var blades = '';
 for (var i = 0; i < 5; i++) blades += '<path transform="rotate(' + i * 72 + ')" d="M-5-10C-18-28-15-48 5-46C27-44 31-26 18-14C8-7 0-8-5-10Z"/>';
 var node = E('span', { 'class': 'lf-icon', 'aria-hidden': 'true' });
 node.innerHTML = '<svg viewBox="0 0 120 120"><g transform="translate(60 60)" fill="currentColor" opacity=".85">' + blades + '</g><circle cx="60" cy="60" r="9" fill="var(--surface)" stroke="currentColor" stroke-width="2"/></svg>';
 return node;
}
return view.extend({
 load: function() { return L.resolveDefault(callGetStatus(), {}); },
 cleanup: function() {
  if (this.poller) poll.remove(this.poller);
  if (this.frame) cancelAnimationFrame(this.frame);
  if (this.animation) this.animation.cancel();
  if (this.observer) this.observer.disconnect();
  if (this.visibility) document.removeEventListener('visibilitychange', this.visibility);
  if (this.leave) window.removeEventListener('pagehide', this.leave);
  if (this.visibility) window.removeEventListener('pageshow', this.visibility);
  if (this.motion && this.visibility) this.motion.removeEventListener('change', this.visibility);
  this.poller = this.frame = this.animation = this.observer = null;
  this.disposed = true;
 },
 syncAnimation: function() {
  if (!this.animation || this.disposed) return;
  var s = this.status || {}, pwm = number(s.pwm_percent);
  var output = pwm == null ? 0 : pwm;
  this.target = yes(s.supported) && output > 0 ? Math.max(.2, Math.min(2.2, output / 62)) : 0;
  if (this.frame) cancelAnimationFrame(this.frame);
  this.frame = null;
  if (document.hidden || !this.root.isConnected || this.motion.matches || this.target === 0) { this.animation.pause(); return; }
  this.animation.play();
  var last = 0, owner = this;
  function ease(timestamp) {
   var dt = last ? Math.min(timestamp - last, 100) : 16; last = timestamp;
   owner.rate += (owner.target - owner.rate) * (1 - Math.exp(-dt / 180));
   owner.animation.updatePlaybackRate(owner.rate);
   if (Math.abs(owner.rate - owner.target) > .003) owner.frame = requestAnimationFrame(ease);
   else { owner.rate = owner.target; owner.animation.updatePlaybackRate(owner.rate); owner.frame = null; }
  }
  if (Math.abs(this.rate - this.target) > .003) this.frame = requestAnimationFrame(ease);
 },
 updateStatus: function(status, failed) {
  if (this.disposed) return;
  this.status = failed ? {} : status || {};
  var s = this.status, supported = yes(s.supported), pwmSupported = yes(s.pwm_supported), manual = s.mode === 'manual';
  this.badge.dataset.state = failed || !supported ? 'error' : 'running';
  this.badge.lastChild.textContent = failed ? _('Status unavailable') : !supported ? _('Unsupported device') : manual ? _('Manual') : _('Kernel control');
  this.device.textContent = s.model_name || s.board_name || _('Device unavailable');

  var notes = [];
  if (failed) notes.push(_('Unable to read fan status. Retrying automatically.'));
  else if (!pwmSupported) notes.push(_('No pwm-fan hwmon interface was detected. The kernel may still control the fan.'));
  else if (manual && !yes(s.pwm_writable)) notes.push(_('Manual mode requires write access to pwm1.'));
  else if (manual) notes.push(_('Manual mode writes PWM directly and may conflict with the kernel thermal governor.'));
  if (!failed && s.rpm_source === 'estimated')
   notes.push(_('No tachometer input — RPM is estimated from PWM duty (maximum %s rpm).').format(number(s.max_rpm) || 3000));
  this.note.textContent = notes.join(' ');
  this.note.className = (failed || !pwmSupported) ? 'lf-note lf-error' : 'lf-note lf-muted';

  this.cpu.textContent = temperature(s.zone_temp);
  this.pwm.textContent = percent(s.pwm_percent);
  var rpmValue = number(s.rpm), estimated = yes(s.rpm_estimated);
  this.rpm.textContent = rpmValue == null ? '—' : (estimated ? '≈' : '') + String(Math.round(rpmValue));
  this.rpmLabel.textContent = _('RPM');
  this.rpm.setAttribute('aria-label', rpmValue == null ? _('RPM') : estimated ? _('Estimated from PWM duty') : _('Measured speed'));
  this.mode.textContent = supported ? modeLabel(s.mode) : '—';
  this.modeDetail.textContent = supported ? kernelDetail(s) : '—';
  this.updateProgress('cpu', number(s.zone_temp), number(s.zone_max_trip));
  this.updateProgress('pwm', number(s.pwm_percent), 100);
  if (!failed && !this.dirty && this.modeInputs) this.syncControls(s);
  this.syncAnimation();
 },
 updateProgress: function(key, value, maximum) {
  var bar = this.progress[key], valid = value != null && maximum != null && maximum > 0;
  var ratio = valid ? Math.max(0, Math.min(100, value / maximum * 100)) : 0;
  bar.firstChild.style.width = ratio + '%';
  bar.dataset.warning = String(key === 'cpu' && valid && ratio >= 80);
  if (valid) { bar.setAttribute('aria-valuenow', ratio.toFixed(1)); bar.setAttribute('aria-valuetext', value + ' / ' + maximum); }
  else { bar.removeAttribute('aria-valuenow'); bar.setAttribute('aria-valuetext', '—'); }
 },
 pollStatus: function() {
  if (this.disposed || document.hidden) return Promise.resolve();
  return callGetStatus().then(function(s) { this.updateStatus(s); }.bind(this), function() { this.updateStatus({}, true); }.bind(this));
 },
 selectedMode: function() {
  var mode = 'monitor';
  (this.modeInputs || []).forEach(function(input) { if (input.checked) mode = input.value; });
  return mode;
 },
 updatePwmState: function() {
  var manual = this.selectedMode() === 'manual';
  this.pwmInput.disabled = !manual;
  this.pwmHint.textContent = manual
   ? _('0 stops the fan; 100 uses maximum PWM.')
   : _('The kernel thermal governor controls the fan; the slider is disabled.');
  this.updateRpmPreview();
 },
 updateRpmPreview: function() {
  if (!this.rpmPreview || !this.maxRpmInput) return;
  if (this.selectedMode() !== 'manual') {
   this.rpmPreview.textContent = '';
   return;
  }
  var pwm = Number(this.pwmInput.value), maxRpm = Number(this.maxRpmInput.value);
  if (!isFinite(pwm)) pwm = 0;
  if (!isFinite(maxRpm)) maxRpm = 3000;
  pwm = Math.max(0, Math.min(100, Math.round(pwm)));
  maxRpm = Math.max(500, Math.min(10000, Math.round(maxRpm)));
  var raw = Math.round(pwm * 255 / 100);
  this.rpmPreview.textContent = _('Estimated fan speed: %s rpm').format('≈ ' + Math.round(raw * maxRpm / 255));
 },
 syncControls: function(status) {
  var manual = status.mode === 'manual', pwm = number(status.manual_pwm);
  (this.modeInputs || []).forEach(function(input) { input.checked = input.value === (manual ? 'manual' : 'monitor'); });
  if (!this.pwmInput) return;
  var value = pwm == null ? 50 : Math.max(0, Math.min(100, Math.round(pwm)));
  this.pwmInput.value = String(value);
  this.pwmOutput.textContent = value + '%';
  if (this.maxRpmInput) {
   var maxRpm = number(status.max_rpm);
   maxRpm = maxRpm == null ? 3000 : Math.max(500, Math.min(10000, Math.round(maxRpm)));
   this.maxRpmInput.value = String(maxRpm);
  }
  this.updatePwmState();
 },
 buildSettings: function() {
  var owner = this;
  owner.modeCards = [];
  owner.modeInputs = [];
  function modeCard(value, title, description) {
   var id = 'lf-mode-' + value;
   var input = E('input', { id: id, name: 'lf-mode', type: 'radio', value: value, 'class': 'cbi-input-radio', 'aria-label': title });
   input.checked = value === 'monitor';
   input.addEventListener('change', function() { owner.dirty = true; owner.updatePwmState(); });
   owner.modeInputs.push(input);
   var card = E('span', { 'class': 'cbi-radio' }, [ input, E('label', { 'for': id }),
    E('span', {}, [ E('strong', {}, title), E('small', {}, description) ]) ]);
   owner.modeCards.push(card);
   return card;
  }
  var modeGroup = [
   modeCard('monitor', _('Kernel control'), _('Read-only telemetry; the kernel thermal governor controls the fan.')),
   modeCard('manual', _('Manual'), _('Write PWM directly; may conflict with the kernel governor.'))
  ];
  owner.pwmInput = E('input', { id: 'lf-pwm', type: 'range', min: '0', max: '100', step: '1', 'aria-label': _('PWM duty (%)') });
  owner.pwmInput.value = '50';
  owner.pwmOutput = E('output', { 'class': 'range-value', 'for': 'lf-pwm' }, '50%');
  owner.pwmHint = E('p', { 'class': 'lf-hint' });
  owner.pwmInput.addEventListener('input', function() {
   owner.dirty = true;
   owner.pwmOutput.textContent = owner.pwmInput.value + '%';
   owner.updateRpmPreview();
  });
  owner.maxRpmInput = E('input', { id: 'lf-max-rpm', type: 'number', min: '500', max: '10000', step: '100', 'class': 'lf-number-input', 'aria-label': _('Maximum fan speed, rpm') });
  owner.maxRpmInput.value = '3000';
  owner.maxRpmInput.addEventListener('input', function() {
   owner.dirty = true;
   owner.updateRpmPreview();
  });
  owner.rpmPreview = E('p', { 'class': 'lf-hint lf-rpm-preview' });
  owner.applyNote = E('p', { 'class': 'lf-apply-note', role: 'status' });
  owner.applyButton = E('button', { type: 'button', 'class': 'lf-apply' }, _('Apply'));
  owner.applyButton.addEventListener('click', function() { owner.applySettings(); });
  owner.updatePwmState();
  return E('section', { 'class': 'lf-card lf-settings' }, [
   E('h3', { 'class': 'lf-settings-title' }, _('Basic settings')),
   E('div', { 'class': 'lf-field' }, [
    E('span', { 'class': 'lf-field-title' }, _('Control mode')),
    E('div', { 'class': 'lf-mode-group' }, modeGroup)
   ]),
   E('div', { 'class': 'lf-field' }, [
    E('label', { 'class': 'lf-field-title', 'for': 'lf-pwm' }, _('PWM duty (%)')),
    E('div', { 'class': 'lf-pwm-row' }, [ owner.pwmInput, owner.pwmOutput ]),
    owner.pwmHint
   ]),
   E('div', { 'class': 'lf-field' }, [
    E('label', { 'class': 'lf-field-title', 'for': 'lf-max-rpm' }, _('Maximum fan speed, rpm')),
    owner.maxRpmInput,
    E('p', { 'class': 'lf-hint' }, _('Used only to estimate RPM when no tachometer is present.')),
    owner.rpmPreview
   ]),
   E('div', { 'class': 'lf-actions' }, [ owner.applyButton, owner.applyNote ])
  ]);
 },
 applySettings: function() {
  var owner = this, mode = this.selectedMode(), pwm = Number(this.pwmInput.value);
  if (!isFinite(pwm)) pwm = 0;
  pwm = Math.max(0, Math.min(100, Math.round(pwm)));
  var maxRpm = Number(this.maxRpmInput.value);
  if (!isFinite(maxRpm)) maxRpm = 3000;
  maxRpm = Math.max(500, Math.min(10000, Math.round(maxRpm)));
  this.applyButton.disabled = true;
  this.applyNote.className = 'lf-apply-note';
  this.applyNote.textContent = _('Applying…');
  return callApply(mode, pwm, maxRpm).then(function(result) {
   owner.applyButton.disabled = false;
   if (result && result.ok === false) {
    owner.applyNote.className = 'lf-apply-note lf-error';
    owner.applyNote.textContent = _('Apply failed: %s').format(translatedError(result.error));
    return;
   }
   owner.dirty = false;
   owner.applyNote.className = 'lf-apply-note lf-success';
   owner.applyNote.textContent = _('Settings applied.');
   owner.updateStatus(result || {});
  }, function(error) {
   owner.applyButton.disabled = false;
   owner.applyNote.className = 'lf-apply-note lf-error';
   owner.applyNote.textContent = _('Apply failed: %s').format(translatedError(error, _('request failed')));
  });
 },
 render: function(data) {
  this.cleanup(); this.disposed = false; this.rate = 1; this.dirty = false;
  var owner = this, initial = data || {};
  owner.badge = E('span', { 'class': 'lf-chip' }, [ E('i'), E('span') ]); owner.device = E('span', { 'class': 'lf-tag' }); owner.note = E('p', { 'class': 'lf-note lf-muted', role: 'status' });
  var interval = Math.max(2, Math.min(30, number(initial.poll_interval) || 5));
  owner.progress = {};
  function progress(key, label) {
   return owner.progress[key] = E('div', { 'class': 'lf-progress lf-progress-' + key, role: 'progressbar', 'aria-label': label, 'aria-valuemin': '0', 'aria-valuemax': '100' }, [E('span', { 'class': 'lf-progress-fill' })]);
  }
  owner.cpu = E('span'); owner.pwm = E('span'); owner.rpm = E('span'); owner.rpmLabel = E('small', {}, _('RPM'));
  owner.mode = E('div', { 'class': 'lf-number lf-green' }); owner.modeDetail = E('small', { 'class': 'lf-muted' });
  var svg = fanIcon();
  owner.root = E('div', { 'class': 'lf-page' }, [ E('style', {}, style), E('div', { 'class': 'lf-header' }, [ E('div', { 'class': 'lf-heading' }, [headingIcon(), E('h2', {}, _('Fan Control')) ]),
   E('div', { 'class': 'lf-status' }, [ owner.badge, owner.device, E('span', { 'class': 'lf-muted' }, _('Refresh every %s seconds').format(interval)) ]) ]), owner.note,
   E('div', { 'class': 'lf-card lf-live' }, [
    E('div', { 'class': 'lf-fan-unit' }, [ E('div', { 'class': 'lf-fan-stage' }, [svg, E('div', { 'class': 'lf-fan-value' }, [owner.rpm, owner.rpmLabel])]) ]),
    E('div', { 'class': 'lf-metric' }, [ E('span', { 'class': 'lf-label' }, _('CPU temperature')), E('div', { 'class': 'lf-number lf-blue' }, [ owner.cpu, E('small', {}, ' °C') ]), progress('cpu', _('CPU temperature')) ]),
    E('div', { 'class': 'lf-metric' }, [ E('span', { 'class': 'lf-label' }, _('PWM duty')), E('div', { 'class': 'lf-number lf-purple' }, [ owner.pwm, E('small', {}, ' %') ]), progress('pwm', _('PWM duty')) ]),
    E('div', { 'class': 'lf-metric' }, [ E('span', { 'class': 'lf-label' }, _('Kernel thermal')), owner.mode, owner.modeDetail ])
   ]), owner.buildSettings() ]);
  owner.motion = matchMedia('(prefers-reduced-motion: reduce)'); var rotor = svg.querySelector('.lf-rotor');
  if (rotor.animate) { owner.animation = rotor.animate([{ transform: 'rotate(0deg)' }, { transform: 'rotate(360deg)' }], { duration: 2400, iterations: Infinity }); owner.animation.pause(); }
  owner.visibility = function() { owner.syncAnimation(); if (!document.hidden) owner.pollStatus(); };
  document.addEventListener('visibilitychange', owner.visibility); owner.motion.addEventListener('change', owner.visibility);
  owner.leave = function(event) {
   if (!event.persisted) { owner.cleanup(); return; }
   if (owner.frame) cancelAnimationFrame(owner.frame);
   owner.frame = null;
   if (owner.animation) owner.animation.pause();
  };
  window.addEventListener('pagehide', owner.leave); window.addEventListener('pageshow', owner.visibility);
  var attached = false;
  owner.observer = new MutationObserver(function() {
   if (owner.root.isConnected) {
    if (!attached) { attached = true; owner.syncAnimation(); }
    var html = document.documentElement, body = document.body;
    var theme = html.className + ' ' + body.className + ' ' + html.getAttribute('data-theme') + ' ' + body.getAttribute('data-theme');
    var background = getComputedStyle(body).backgroundColor.match(/\d+/g);
    owner.root.classList.toggle('lf-dark', /\b(?:dark|mode-dark|argon-dark)\b/i.test(theme) || !!(background && Number(background[0]) < 100));
   } else if (attached) owner.cleanup();
  });
  owner.observer.observe(document.body, { childList: true, attributes: true, attributeFilter: ['class', 'style', 'data-theme'] });
  owner.observer.observe(document.getElementById('view') || document.getElementById('maincontent') || document.body, { childList: true });
  owner.observer.observe(document.documentElement, { attributes: true, attributeFilter: ['class', 'style', 'data-theme'] });
  owner.updateStatus(initial); owner.poller = owner.pollStatus.bind(owner); poll.add(owner.poller, interval);
  return owner.root;
 }
});
