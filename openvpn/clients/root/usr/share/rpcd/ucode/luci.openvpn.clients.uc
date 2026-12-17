#!/usr/bin/env ucode
'use strict';
import { readfile, lstat } from 'fs';
import { cursor } from 'uci';
import { connect } from 'ubus';

const bus = connect();

function parse(text) {
	if (!text || !match(text, /\nEND\r?\n?$/))
		return null;

	let rows = [], by_peer = {}, updated, columns = {}, section, header = false;
	let sep = substr(text, 0, 6) == 'TITLE\t' ? '\t' : ',';
	for (let line in split(text, '\n')) {
		let v = split(rtrim(line, '\r'), sep);
		if (v[0] == 'Updated' || v[0] == 'TIME') {
			updated = v[1];
		}
		else if (v[0] == 'Common Name' && v[1] == 'Real Address') {
			section = 'clients';
			header = true;
		}
		else if (v[0] == 'ROUTING TABLE') {
			section = 'routes';
		}
		else if (v[0] == 'GLOBAL STATS' || v[0] == 'END') {
			section = null;
		}
		else if (section == 'clients') {
			if (length(v) != 5) return null;
			let row = { name: v[0], remote: v[1], addresses: [], rx: v[2], tx: v[3], since: v[4] };
			push(rows, row);
			by_peer[v[0] + ',' + v[1]] = row;
		}
		else if (section == 'routes') {
			let row = by_peer[v[1] + ',' + v[2]];
			if (row && match(v[0], /^[A-Fa-f0-9:.]+$/) && !match(v[0], /C$/))
				push(row.addresses, v[0]);
		}
		else if (v[0] == 'HEADER' && v[1] == 'CLIENT_LIST') {
			for (let i = 2; i < length(v); i++) columns[v[i]] = i - 1;
			header = true;
		}
		else if (v[0] == 'CLIENT_LIST') {
			let addr = [];
			for (let field in ['Virtual Address', 'Virtual IPv6 Address']) {
				let ip = v[columns[field]];
				if (ip && ip != 'UNDEF') push(addr, ip);
			}
			push(rows, { name: v[columns['Common Name']], remote: v[columns['Real Address']],
				addresses: addr, rx: v[columns['Bytes Received']], tx: v[columns['Bytes Sent']],
				since: v[columns['Connected Since']] });
		}
	}
	if (!header || !updated) return null;
	for (let row in rows)
		if (!row.name || !row.remote || !row.since || !match(row.rx || '', /^[0-9]+$/) || !match(row.tx || '', /^[0-9]+$/))
			return null;
	return { state: 'ok', updated, clients: rows };
}

function snapshot(name) {
	let status = bus.call('network.interface.' + name, 'status', {});
	if (!status) return { state: 'unavailable' };
	if (!status.up) return { state: 'down' };
	let path = '/var/run/openvpn.' + name + '.status';
	let st = lstat(path);
	if (!st || st.type != 'file' || st.size > 1048576) return { state: 'unavailable' };
	let info = parse(readfile(path, 1048576));
	if (!info) return { state: 'unavailable' };
	info.stale = time() - st.mtime > 180;
	return info;
}

function list() {
	let instances = [];
	cursor().foreach('network', 'interface', function(s) {
		let name = s['.name'];
		if (s.proto != 'openvpn' || !match(name, /^[A-Za-z0-9_]+$/)) return;
		let info = snapshot(name);
		info.name = name;
		push(instances, info);
	});
	return { instances };
}

return { 'luci.openvpn.clients': { list: { call: list } } };
