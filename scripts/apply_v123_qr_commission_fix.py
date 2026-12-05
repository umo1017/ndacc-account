#!/usr/bin/env python3
"""Patch V123 against the verified original blob only, preserving all other bytes."""
from pathlib import Path
import hashlib

p = Path("index.html")
raw = p.read_bytes()
assert hashlib.sha1(b"blob " + str(len(raw)).encode() + b"\0" + raw).hexdigest() == "32b6d42f5870f2aa3d740164c8d389e392636e67", "Unexpected base version"
s = raw.decode("utf-8")
marker = 'id="nd-v123-page-permission"'
assert s.count(marker) == 1
start = s.index(marker)
end = s.index("</script>", start)
t = s[start:end]
changes = [
(r"if(d?.authorized!==true||typeof d.challenge_id!=='string'||typeof d.qr_image!=='string'||!/^data:image\/png;base64,[A-Za-z0-9+/=]+$/.test(d.qr_image))throw Error('未获得有效权限二维码');",
"if(d?.authorized!==true||typeof d.challenge_id!=='string'||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(d.challenge_id)||d.qr_payload!=='NDACC-PAGE-V123:'+d.challenge_id)throw Error('未获得有效权限二维码');challenge=d.challenge_id;if(typeof window.qrcode!=='function')throw Error('二维码组件未加载，请重试');const code=window.qrcode(0,'M');code.addData(d.qr_payload);code.make();const qrSource=code.createDataURL(6,24);"),
("img.alt='权限二维码';img.src=d.qr_image;", "img.alt='权限二维码';img.src=qrSource;"),
("else if(scope==='salary')card.append(make('small',Number.isFinite(Number(r.net_amount))", "else if(scope==='salary'||scope==='commission')card.append(make('small',Number.isFinite(Number(r.net_amount))")
]
for old,new in changes:
    assert t.count(old) == 1 and s.count(old) == 1, "Unexpected source structure"
    t=t.replace(old,new,1)
assert "qrcode-generator@1.4.4/qrcode.js" in s and "d.qr_image" not in t
patched=(s[:start]+t+s[end:]).encode("utf-8")
assert patched != raw
p.write_bytes(patched)
print("V123 QR/commission patch applied: three exact replacements.")
