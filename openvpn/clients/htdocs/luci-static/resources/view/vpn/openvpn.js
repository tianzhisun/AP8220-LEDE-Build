'use strict';
'require view';
'require form';
'require network';
'require uci';
'require fs';
'require ui';
'require openvpnclients';

function isVPN(sid) {
	return /^[a-zA-Z0-9_]+$/.test(sid) && uci.get('network', sid, 'proto') === 'openvpn';
}

function control(sid, up, ev) {
	ev.preventDefault();
	if (!isVPN(sid) || !L.hasViewPermission()) return;
	if (!up && !window.confirm('停止 %s 会断开该实例的所有客户端，确定继续？'.format(sid))) return;
	const btn = ev.currentTarget;
	btn.disabled = true;
	return fs.exec(up ? '/sbin/ifup' : '/sbin/ifdown', [sid]).then(res => {
		if (res.code !== 0) throw new Error('接口操作失败');
		ui.addNotification(null, E('p', {}, ['已请求%s %s，请查看上方客户端状态。'.format(up ? '启动' : '停止', sid)]), 'info');
	}).catch(err => ui.addNotification(null, E('p', {}, [document.createTextNode(err.message)])))
	.finally(() => { btn.disabled = false; });
}

return view.extend({
	load: function() {
		return Promise.all([uci.load('network'), network.getNetworks()]);
	},

	render: function() {
		const m = new form.Map('network');
		const s = m.section(form.GridSection, 'interface', 'OpenVPN 实例');
		s.filter = isVPN;
		s.anonymous = false;
		s.addremove = true;
		s.addbtntitle = '添加实例';
		s.modaltitle = sid => 'OpenVPN » ' + sid;
		s.handleAdd = function(ev, name) {
			if (!/^[a-zA-Z0-9_]{1,15}$/.test(name) || uci.get('network', name))
				return ui.addNotification(null, E('p', {}, ['请使用未占用的接口名，限 1–15 位字母、数字或下划线。']));
			const sid = uci.add('network', 'interface', name);
			uci.set('network', sid, 'proto', 'openvpn');
			uci.set('network', sid, 'auto', '0');
			this.map.addedSection = sid;
			return this.renderMoreOptionsModal(sid);
		};
		s.handleRemove = function(sid, ev) {
			if (isVPN(sid) && window.confirm('确定删除 OpenVPN 实例 %s？'.format(sid)))
				return form.GridSection.prototype.handleRemove.call(this, sid, ev);
		};
		s.addModalOptions = function(section, sid) {
			if (!isVPN(sid)) throw new Error('无效的 OpenVPN 接口');
			section.tab('general', _('General Settings'));
			const auto = section.taboption('general', form.Flag, 'auto', '开机自动启动');
			auto.default = '1';
			auto.rmempty = false;
			return network.instantiateNetwork(sid, 'openvpn').renderFormOptions(section);
		};
		for (const [key, title] of [['ovpnproto', '协议'], ['port', '端口'], ['dev', '设备'], ['auto', '开机启动']]) {
			const o = s.option(form.DummyValue, '_show_' + key, title);
			o.modalonly = false;
			o.cfgvalue = sid => {
				const val = uci.get('network', sid, key);
				return key === 'auto' ? (val === '0' ? '否' : '是') : (val || '—');
			};
		}
		s.renderRowActions = function(sid) {
			const cell = form.GridSection.prototype.renderRowActions.call(this, sid);
			const buttons = [true, false].map(up => E('button', {
				'type': 'button', 'class': 'cbi-button cbi-button-neutral',
				'disabled': this.map.readonly || !L.hasViewPermission() || null,
				'click': control.bind(null, sid, up)
			}, [up ? '启动' : '停止']));
			cell.lastChild.prepend(...buttons);
			return cell;
		};
		return m.render().then(nodes => E('div', {}, [
			E('h2', {}, ['OpenVPN']),
			E('h3', {}, ['已连接客户端']),
			openvpnclients.panel(),
			nodes
		]));
	}
});
