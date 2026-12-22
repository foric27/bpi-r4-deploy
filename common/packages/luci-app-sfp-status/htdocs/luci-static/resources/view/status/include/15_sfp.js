'use strict';
'require baseclass';
'require rpc';
'require uci';

/*
 * Блок SFP на странице «Статус → Обзор» LuCI: показывает DOM-телеметрию модулей
 * SFP+ (температура, напряжение, ток смещения, мощности RX/TX), тип модуля,
 * состояние здоровья по флагам/порогам SFF-8472 и счётчики ошибок линии.
 * Данные берутся у ubus-объекта luci.sfp-status; список опрашиваемых портов
 * задан в /etc/config/sfp-status (по умолчанию sfp-wan и sfp-lan).
 */

const callGetStatuses = rpc.declare({
	object: 'luci.sfp-status',
	method: 'getStatuses',
	params: [ 'interface' ],
	expect: {}
});

let lastSuccessfulReply = null;

function resolveWithTimeout(promise, fallback, timeoutMs) {
	return new Promise(function(resolve) {
		let settled = false;
		const timer = window.setTimeout(function() {
			if (settled)
				return;

			settled = true;
			resolve(fallback);
		}, timeoutMs > 0 ? timeoutMs : 4000);

		Promise.resolve(L.resolveDefault(promise, fallback)).then(function(value) {
			if (settled)
				return;

			settled = true;
			window.clearTimeout(timer);
			resolve(value);
		}).catch(function() {
			if (settled)
				return;

			settled = true;
			window.clearTimeout(timer);
			resolve(fallback);
		});
	});
}

function valueOrDash(value) {
	if (value == null)
		return '-';

	const stringValue = String(value).trim();
	return stringValue !== '' ? stringValue : '-';
}

function translateUnit(unit) {
	switch (String(unit || '').trim()) {
	case '°C':
		return _('°C');

	case 'V':
		return _('V');

	case 'mA':
		return _('mA');

	case 'dBm':
		return _('dBm');

	case 'dB':
		return _('dB');

	default:
		return unit ? String(unit) : '';
	}
}

function boundText(value, signed) {
	const number = Number(value);

	if (signed && isFinite(number) && number > 0)
		return '+' + String(value);

	return String(value);
}

function formatMeasurement(entry) {
	if (!entry || entry.value == null)
		return '';

	const value = String(entry.value).trim();
	if (value === '')
		return '';

	const unit = translateUnit(entry.unit);
	const thresholds = entry.thresholds || {};
	const signed = String(entry.unit || '').trim() === 'dBm';
	let text = value + (unit ? ' ' + unit : '');

	if (thresholds.low_warning != null && String(thresholds.low_warning).trim() !== '' &&
	    thresholds.high_warning != null && String(thresholds.high_warning).trim() !== '') {
		text += ' (' + _('norm') + ': ' +
			boundText(thresholds.low_warning, signed) + ' … ' +
			boundText(thresholds.high_warning, signed) +
			(unit ? ' ' + unit : '') + ')';
	}

	if (entry.margin != null && String(entry.margin).trim() !== '') {
		const marginUnit = translateUnit(entry.margin_unit || entry.unit);
		text += ', ' + _('margin') + ' ' + String(entry.margin).trim() +
			(marginUnit ? ' ' + marginUnit : '');
	}

	return text;
}

function describeWavelength(status) {
	const raw = String(status?.wavelength || '').trim();
	if (raw === '')
		return '';

	const match = /^([0-9]+(?:\.[0-9]+)?)\s*nm$/i.exec(raw);
	if (!match)
		return raw;

	return match[1] + ' ' + _('nm');
}

function describeLength(status) {
	const raw = String(status?.length || '').trim();
	if (raw === '')
		return '';

	const match = /^([0-9]+(?:\.[0-9]+)?)\s*(km|m)$/i.exec(raw);
	if (!match)
		return raw;

	return match[1] + ' ' + (match[2].toLowerCase() === 'km' ? _('km') : _('m'));
}

function describeModuleType(status) {
	const media = status?.media;
	const transceiver = String(status?.transceiver_type || '').toLowerCase();
	const lengthType = String(status?.length_type || '').trim().toLowerCase();
	const parts = [];

	if (media === 'optical') {
		parts.push(_('Optical'));

		if (transceiver.indexOf('single mode') >= 0 || lengthType === 'smf')
			parts.push(_('single-mode'));
		else if (transceiver.indexOf('multi mode') >= 0 || transceiver.indexOf('multimode') >= 0 || /^om[1-5]$/.test(lengthType))
			parts.push(_('multimode'));
	}
	else if (media === 'dac') {
		parts.push('DAC');

		if (transceiver.indexOf('passive') >= 0)
			parts.push(_('passive'));
		else if (transceiver.indexOf('active') >= 0)
			parts.push(_('active'));
	}
	else {
		return valueOrDash(status?.transceiver_type || status?.connector);
	}

	const wavelength = describeWavelength(status);
	if (wavelength !== '')
		parts.push(wavelength);

	const length = describeLength(status);
	if (length !== '')
		parts.push(length);

	if (parts.length === 1)
		return parts[0];

	return parts[0] + ' (' + parts.slice(1).join(', ') + ')';
}

function healthState(status) {
	switch (status?.health) {
	case 'ok':
		return { text: _('Normal'), className: 'label label-success' };

	case 'warning':
		return { text: _('Warning'), className: 'label label-warning' };

	case 'alarm':
		return { text: _('Alarm'), className: 'label label-danger' };

	default:
		return { text: _('No data'), className: 'label' };
	}
}

function renderHealth(status) {
	const state = healthState(status);
	return E('span', { 'class': state.className }, [ state.text ]);
}

function renderDomSupport(status) {
	if (status?.dom_supported === false)
		return _('No');

	if (status?.dom_supported === true)
		return _('Yes');

	return '-';
}

function measurementText(status, key) {
	const entry = status?.diagnostics ? status.diagnostics[key] : null;
	const text = formatMeasurement(entry);

	if (text !== '')
		return text;

	// Сырой EEPROM-дамп старого формата: верхнеуровневые поля уже содержат
	// декодированное значение с единицей — показываем его до проверки DOM.
	const topLevel = status?.dom_supported === false ? null : status?.[key];
	if (topLevel != null && String(topLevel).trim() !== '')
		return String(topLevel).trim();

	if (status?.dom_supported === false && (key === 'rx_power' || key === 'tx_power'))
		return _('DOM is not supported (passive DAC)');

	return '-';
}

function errorBreakdown(status) {
	const errors = status?.errors;
	if (!errors || typeof errors !== 'object')
		return [];

	const counters = [
		{ key: 'rx_fcs_errors', label: _('FCS errors') },
		{ key: 'rx_short_errors', label: _('Short frames') },
		{ key: 'rx_long_errors', label: _('Long frames') },
		{ key: 'rx_checksum_errors', label: _('Checksum errors') },
		{ key: 'rx_overflow', label: _('RX overflow') },
		{ key: 'tx_skip', label: _('TX skip') },
		{ key: 'tx_collisions', label: _('TX collisions') }
	];
	const parts = [];

	for (let index = 0; index < counters.length; index++) {
		const count = Number(errors[counters[index].key]);

		if (isFinite(count) && count > 0)
			parts.push(counters[index].label + ': ' + count);
	}

	return parts;
}

function renderLineErrors(status) {
	if (!status?.errors || typeof status.errors !== 'object')
		return '-';

	const total = Number(status.errors_total);
	const breakdown = errorBreakdown(status);
	const children = [];

	if (!isFinite(total) || total === 0) {
		children.push(E('span', { 'class': 'label label-success' }, [ _('No errors') ]));
	}
	else {
		children.push(E('span', { 'class': 'label label-warning' }, [
			N_(total, '%d error', '%d errors').format(total)
		]));

		if (breakdown.length)
			children.push(E('span', {}, [ ' ' + breakdown.join(', ') ]));
	}

	return children;
}

function renderFieldValue(field, status) {
	return field.render ? field.render(status) : valueOrDash(status?.[field.key]);
}

function normalizeModuleLabel(value) {
	const label = valueOrDash(value);
	const lower = label.toLowerCase();

	switch (lower) {
	case 'sfppan':
	case 'sfp-pan':
	case 'sfp_wan':
	case 'sfp-wan':
	case 'sfpwan':
		return 'SFP-WAN';

	case 'sfpuan':
	case 'sfp-uan':
	case 'sfp_lan':
	case 'sfp-lan':
	case 'sfplan':
		return 'SFP-LAN';

	default:
		return label;
	}
}

function normalizeContent(content) {
	return Array.isArray(content) ? content : [ content ];
}

function buildTable(fields, status) {
	const table = E('table', { 'class': 'table' });

	for (let index = 0; index < fields.length; index++) {
		const field = fields[index];
		const content = renderFieldValue(field, status);

		table.appendChild(E('tr', { 'class': 'tr' }, [
			E('td', {
				'class': 'td left',
				'width': '33%'
			}, [ field.label ]),
			E('td', {
				'class': 'td left'
			}, normalizeContent(content))
		]));
	}

	return table;
}

const widgetStyle = [
	'.sfp-overview-widget .table{margin:0}'
].join('\n');

function buildModuleBlock(title, fields, status) {
	const children = [];

	if (title)
		children.push(E('div', { 'class': 'sfp-module-title' }, [ title ]));

	children.push(E('div', {}, [ buildTable(fields, status) ]));

	return E('div', { 'class': 'sfp-module' }, children);
}

function buildMergedFields(modules) {
	const fields = [
		{ label: _('SFP Name'), key: 'module_name' },
		{ label: _('Type'), render: function(status) { return describeModuleType(status); } },
		{ label: _('Health'), render: function(status) { return renderHealth(status); } },
		{ label: _('Temperature'), render: function(status) { return measurementText(status, 'temperature'); } },
		{ label: _('SFP Speed'), key: 'speed' },
		{ label: _('Voltage'), render: function(status) { return measurementText(status, 'voltage'); } },
		{ label: _('Bias Current'), render: function(status) { return measurementText(status, 'bias_current'); } },
		{ label: _('RX Power'), render: function(status) { return measurementText(status, 'rx_power'); } },
		{ label: _('TX Power'), render: function(status) { return measurementText(status, 'tx_power'); } },
		{ label: _('Date of manufacture'), render: function(status) { return valueOrDash(status?.date_code); } }
	];

	for (let index = 0; index < modules.length; index++) {
		if (modules[index]?.errors && typeof modules[index].errors === 'object') {
			fields.push({ label: _('Line errors'), render: function(status) { return renderLineErrors(status); } });
			break;
		}
	}

	return fields;
}

function buildMergedTable(modules, fields) {
	const table = E('table', { 'class': 'table' });
	const headerCells = [
		E('th', { 'class': 'th left', 'width': '24%' }, [ _('Module') ])
	];

	for (let index = 0; index < modules.length; index++)
		headerCells.push(E('th', { 'class': 'th left' }, [ normalizeModuleLabel(modules[index]?.module_slot || modules[index]?.interface) ]));

	table.appendChild(E('tr', { 'class': 'tr table-titles' }, headerCells));

	for (let fieldIndex = 0; fieldIndex < fields.length; fieldIndex++) {
		const field = fields[fieldIndex];
		const rowCells = [
			E('td', { 'class': 'td left', 'width': '24%' }, [ field.label ])
		];

		for (let moduleIndex = 0; moduleIndex < modules.length; moduleIndex++)
			rowCells.push(E('td', { 'class': 'td left' }, normalizeContent(renderFieldValue(field, modules[moduleIndex]))));

		table.appendChild(E('tr', { 'class': 'tr' }, rowCells));
	}

	return table;
}

function buildMergedOverview(modules) {
	return E('div', {}, [
		buildMergedTable(modules, buildMergedFields(modules)),
		E('div', { 'class': 'sfp-module-title' }, [ _('Details') ]),
		buildMergedTable(modules, buildDetailsFields())
	]);
}

function normalizeModules(modules) {
	return (Array.isArray(modules) ? modules : []).filter(function(module) {
		return module && module.supported !== false;
	}).sort(function(left, right) {
		return normalizeModuleLabel(left.module_slot || left.interface).localeCompare(normalizeModuleLabel(right.module_slot || right.interface), undefined, {
			numeric: true,
			sensitivity: 'base'
		});
	});
}

function unavailableError(status) {
	if (status?.error)
		return _(status.error);

	// При явном интерфейсе без DOM бэкенд кладёт ошибку в modules[0].error.
	const modules = Array.isArray(status?.modules) ? status.modules : [];
	if (modules[0]?.error)
		return _(modules[0].error);

	return _('Unavailable');
}

function renderUnavailable(status) {
	// Текст ошибки приходит от бэкенда по-английски; переводим его через тот же
	// каталог (если перевода нет, _() вернёт исходную строку).
	const fields = [
		{ label: _('Status'), render: function() { return valueOrDash(unavailableError(status)); } }
	];
	const interfaces = Array.isArray(status?.interfaces) ? status.interfaces : [];

	if (status?.interface)
		fields.push({ label: _('Interface'), render: function() { return valueOrDash(status.interface); } });

	if (interfaces.length)
		fields.push({ label: _('SFP Interfaces'), render: function() { return interfaces.join(', '); } });

	return buildModuleBlock(null, fields, status || {});
}


function buildModuleFields(status, options) {
	const fields = [];
	const sectionTitle = options && options.sectionTitle;

	if (options && options.showModuleRow)
		fields.push({ label: _('Module'), render: function() { return normalizeModuleLabel(status?.module_slot || status?.interface); } });

	if (status?.interface && String(status.interface) !== String(sectionTitle))
		fields.push({ label: _('Interface'), render: function() { return valueOrDash(status.interface); } });

	fields.push(
		{ label: _('SFP Name'), key: 'module_name' },
		{ label: _('Type'), render: function(current) { return describeModuleType(current); } },
		{ label: _('Health'), render: function(current) { return renderHealth(current); } },
		{ label: _('Temperature'), render: function(current) { return measurementText(current, 'temperature'); } },
		{ label: _('SFP Speed'), key: 'speed' },
		{ label: _('Voltage'), render: function(current) { return measurementText(current, 'voltage'); } },
		{ label: _('Bias Current'), render: function(current) { return measurementText(current, 'bias_current'); } },
		{ label: _('RX Power'), render: function(current) { return measurementText(current, 'rx_power'); } },
		{ label: _('TX Power'), render: function(current) { return measurementText(current, 'tx_power'); } },
		{ label: _('Date of manufacture'), render: function(current) { return valueOrDash(current?.date_code); } }
	);

	if (status?.errors && typeof status.errors === 'object')
		fields.push({ label: _('Line errors'), render: function(current) { return renderLineErrors(current); } });

	return fields;
}

function buildDetailsFields(status) {
	return [
		{ label: _('Serial number'), render: function(current) { return valueOrDash(current?.serial); } },
		{ label: _('Revision'), render: function(current) { return valueOrDash(current?.vendor_revision); } },
		{ label: _('OUI'), render: function(current) { return valueOrDash(current?.vendor_oui); } },
		{ label: _('Connector'), render: function(current) { return valueOrDash(current?.connector); } },
		{ label: _('Transceiver type'), render: function(current) { return valueOrDash(current?.transceiver_type); } },
		{ label: _('DOM support'), render: function(current) { return renderDomSupport(current); } }
	];
}

function renderModuleOverview(status, options) {
	if (!status || status.supported === false)
		return renderUnavailable(status);

	const sectionTitle = options && options.title ? options.title : _('SFP');

	return E('div', {}, [
		buildModuleBlock(sectionTitle, buildModuleFields(status, {
			sectionTitle: sectionTitle,
			showModuleRow: options && options.showModuleRow
		}), status),
		buildModuleBlock(_('Details'), buildDetailsFields(status), status)
	]);
}

function renderOverview(reply) {
	const modules = normalizeModules(reply?.modules);
	const children = [ E('style', {}, widgetStyle) ];

	if (!modules.length)
		children.push(renderUnavailable(reply));
	else if (modules.length === 1)
		children.push(renderModuleOverview(modules[0], {
			title: null,
			showModuleRow: true
		}));
	else
		children.push(buildMergedOverview(modules));

	return E('div', { 'class': 'sfp-overview-widget' }, children);
}

function loadStatuses(interfaceName, timeoutMs) {
	const fallback = {
		supported: false,
		interfaces: [],
		modules: [],
		interface: interfaceName || '',
		error: _('Unavailable')
	};

	return new Promise(function(resolve) {
		let settled = false;
		const timer = window.setTimeout(function() {
			if (settled)
				return;

			settled = true;
			resolve(lastSuccessfulReply || fallback);
		}, timeoutMs > 0 ? timeoutMs : 6000);

		Promise.resolve(callGetStatuses(interfaceName)).then(function(status) {
			if (settled)
				return;

			settled = true;
			window.clearTimeout(timer);

			if (Array.isArray(status?.modules) && status.modules.length) {
				lastSuccessfulReply = status;
				resolve(status);
				return;
			}

			resolve(lastSuccessfulReply || status || fallback);
		}).catch(function() {
			if (settled)
				return;

			settled = true;
			window.clearTimeout(timer);
			resolve(lastSuccessfulReply || fallback);
		});
	});
}

return baseclass.extend({
	title: _('SFP'),

	load() {
		return Promise.all([
			resolveWithTimeout(uci.load('sfp-status'), null, 2500),
			L.resolveDefault(loadStatuses(''), {})
		]);
	},

	render(data) {
		const enabled = uci.get('sfp-status', 'settings', 'overview_enabled');

		if (enabled === '0')
			return null;

		return renderOverview(data ? data[1] : null);
	}
});
