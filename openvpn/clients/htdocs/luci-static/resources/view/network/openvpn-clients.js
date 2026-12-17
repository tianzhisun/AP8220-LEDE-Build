'use strict';
'require view';
'require openvpnclients';

return view.extend({
	render: function() {
		return E('div', {}, [E('h2', {}, ['OpenVPN 已连接客户端']), openvpnclients.panel()]);
	},
	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
