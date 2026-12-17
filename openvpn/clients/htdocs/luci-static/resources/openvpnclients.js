'use strict';
'require baseclass';
'require poll';
'require rpc';

const getClients = rpc.declare({
	object: 'luci.openvpn.clients',
	method: 'list',
	reject: true
});

function volume(value) {
	const n = Number(value);
	let k = 0;
	while (k < 4 && n >= 1024 ** (k + 1)) k++;
	return (n / 1024 ** k).toFixed(k ? 2 : 0) + ' ' + ['B', 'KiB', 'MiB', 'GiB', 'TiB'][k];
}

// Never interpret certificate names or other server-supplied values as markup.
function text(value) {
	return document.createTextNode(String(value ?? '—'));
}

function renderInstance(item) {
	const box = E('div', { 'class': 'cbi-section' }, [
		E('h4', {}, [text(item.name + ' · ' + (item.state === 'ok' ?
			(item.stale ? '上次记录 ' : '已连接 ') + item.clients.length : '客户端状态'))])
	]);
	if (item.state !== 'ok') {
		box.appendChild(E('p', {}, [text(item.state === 'down' ?
			'接口已停止' : '暂时无法读取客户端状态，请确认该接口为服务端并等待状态文件更新。')]));
		return box;
	}
	box.appendChild(E('p', {}, [text('OpenVPN 更新于 ' + item.updated +
		(item.stale ? ' · 数据超过 3 分钟未更新，可能已过期' : ''))]));
	if (!item.clients.length) {
		box.appendChild(E('p', {}, [text(item.stale ? '上次记录为空' : '暂无已连接客户端')]));
		return box;
	}
	const table = E('table', { 'class': 'table' }, [
		E('tr', { 'class': 'tr table-titles' }, ['客户端名称', 'VPN 地址', '来源 IP 和端口',
			'服务端接收', '服务端发送', '连接时间'].map(label => E('th', { 'class': 'th' }, [text(label)])))
	]);
	for (const c of item.clients) {
		const values = [c.name, c.addresses.join(' / ') || '—', c.remote, volume(c.rx), volume(c.tx), c.since];
		table.appendChild(E('tr', { 'class': 'tr' }, values.map((value, i) =>
			E('td', { 'class': 'td', 'style': 'white-space:nowrap',
				'title': i === 3 ? c.rx + ' B' : i === 4 ? c.tx + ' B' : '' }, [text(value)]))));
	}
	box.appendChild(E('div', { 'style': 'overflow-x:auto' }, [table]));
	return box;
}

return baseclass.extend({
	panel: function(sid) {
		const body = E('div', {}, [text('正在读取…')]);
		const panel = E('div', { 'style': 'min-width:0;width:100%' }, [
			body, E('small', {}, [text('页面每 5 秒查询一次，数据以 OpenVPN 写入时间为准。')])
		]);
		let busy = false;
		function refresh() {
			if (busy) return;
			busy = true;
			return getClients().then(result => {
				const items = result.instances.filter(i => !sid || i.name === sid);
				body.replaceChildren(...(items.length ? items.map(renderInstance) :
					[text('没有已保存的 OpenVPN 接口')]));
			}).catch(() => {
				body.replaceChildren(text('无法读取客户端状态，请检查访问权限或 RPC 服务。'));
			}).finally(() => { busy = false; });
		}
		function tick() {
			if (!panel.isConnected) {
				poll.remove(tick);
				return;
			}
			return refresh();
		}
		refresh();
		poll.add(tick, 5);
		return panel;
	}
});
