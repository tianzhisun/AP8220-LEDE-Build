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

# Check the source before LuCI minifies variable names.
resources = path.parent.parent
view = (resources / "view/vpn/openvpn.js").read_text()
if "openvpnclients.panel(),\n\t\t\tnodes" not in view:
    raise SystemExit("OpenVPN clients must appear before the instance grid")
if "renderFormOptions(section)" not in view or "form.GridSection" not in view:
    raise SystemExit("Missing netifd OpenVPN instance editor")
