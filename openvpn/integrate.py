"""Add read-only status to the upstream protocol's General tab."""
import sys
from pathlib import Path

path = Path(sys.argv[1])
js = path.read_text()
anchor = "\t\to = s.taboption('general', form.DummyValue, '_dummy');"
if js.count(anchor) != 1 or js.count("'require form';") != 1:
    raise SystemExit("OpenVPN form changed; review client panel placement")
js = js.replace("'require form';", "'require form';\n'require openvpnclients';")
panel = """		o = s.taboption('general', form.DummyValue, '_client_status', '已连接客户端');
		o.renderWidget = function(section_id) {
			return openvpnclients.panel(section_id);
		};

"""
path.write_text(js.replace(anchor, panel + anchor))
