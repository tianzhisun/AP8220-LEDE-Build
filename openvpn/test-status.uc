// Append after the RPC module's functions, before its final return.
const v1 = "OpenVPN CLIENT LIST\nUpdated,2026-12-17 18:20:00\nCommon Name,Real Address,Bytes Received,Bytes Sent,Connected Since\nshared,192.0.2.1:1000,2048,3072,2026-12-17 18:00:00\nshared,192.0.2.1:2000,5,10,2026-12-17 18:09:00\nROUTING TABLE\nVirtual Address,Common Name,Real Address,Last Ref\n10.8.0.2,shared,192.0.2.1:1000,x\nfd42::2,shared,192.0.2.1:1000,x\n192.0.2.0/24,shared,192.0.2.1:1000,x\n10.8.0.99C,shared,192.0.2.1:1000,x\n10.8.0.254,shared,192.0.2.1:2000,x\nGLOBAL STATS\nEND\n";
const v2 = "TITLE,OpenVPN\nTIME,2026-12-17 18:20:00,12345\nHEADER,CLIENT_LIST,Common Name,Real Address,Virtual Address,Virtual IPv6 Address,Bytes Received,Bytes Sent,Connected Since\nCLIENT_LIST,name,[2001:db8::1]:1000,,fd42::2,123,456,2026-12-17 18:10:00\nEND\n";
let rows = parse(v1).clients;
assert(length(rows) == 2 && join('/', rows[0].addresses) == '10.8.0.2/fd42::2');
assert(rows[1].addresses[0] == '10.8.0.254' && rows[0].tx == '3072');
assert(!parse(substr(v1, 0, length(v1)-4)));
for (let raw in [v2, replace(v2, /,/g, '\t')]) {
	let row = parse(raw).clients[0];
	assert(row.remote == '[2001:db8::1]:1000' && row.rx == '123');
	assert(row.addresses[0] == 'fd42::2');
}
print("PASS: OpenVPN status 1/2/3, IPv6, duplicate names, partial write\n");
