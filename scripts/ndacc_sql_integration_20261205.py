"""NDACC SQL integration page patch. Run: python3 scripts/ndacc_sql_integration_20261205.py index.html
Writes index.sql-integration.html; refuses unexpected source and overwrites.
"""
from pathlib import Path
import sys
p=Path(sys.argv[1])
s=p.read_bytes().decode("utf-8")
pairs=[
("""const note=el('p','仅检查当前账号可读取的连接。不修改数据，不执行付款、工资、退款或任何写入接口。HTTP 成功不代表拥有完整数据权限。');const run=el('button','检查全部数据表');""","""const note=el('p','SQL 集成 · 仅发送只读 HEAD 请求，不读取顾客个人资料，不修改数据。请求成功仅代表当前账号的接口查询成功，不代表数据完整或同步完成。');const groups={销售:['nd_pro_beta_orders','nd_pro_beta_order_items','nd_pro_beta_order_member_links','nd_pro_beta_order_member_view','nd_pro_beta_order_sales_assignments','nd_tunai_historical_sales','daily_order_records','daily_settlements'],会员:['nd_pro_beta_member_master','nd_pro_beta_customers','nd_pro_beta_member_links','nd_pro_beta_member_live_summary','nd_pro_beta_member_cards','nd_pro_beta_member_entitlements','nd_pro_beta_wallet_ledger','nd_pro_beta_wallet_verifications'],SKU:['nd_pro_beta_catalog_items','nd_pro_beta_service_prices','nd_pro_beta_services','ndacc_sales_catalog_v480','order_product_catalog','inventory_movements','inventory_transfers']};groups.全部=[...new Set([...expected,...Object.values(groups).flat(),'ndacc_quotation_drafts_v1','ndacc_quotation_draft_items_v1'])];let scope='全部';const tabs=el('div');tabs.style.cssText='display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px';const run=el('button','检查全部数据表');"""),
("""box.append(note,run,refresh,status,list);""","""box.append(note,tabs,run,refresh,status,list);for(const key of Object.keys(groups)){const b=el('button',key);b.onclick=()=>{if(running)return;scope=key;run.textContent='检查'+key+'数据表';status.textContent='尚未运行 '+key;for(const x of tabs.children){x.setAttribute('aria-pressed',String(x===b));x.style.background=x===b?'#e9ddca':'';}paint();};b.setAttribute('aria-pressed',String(key===scope));if(key===scope)b.style.background='#e9ddca';tabs.append(b);}"""),
("""r.ok?'HTTP '+r.status+' · 可访问':r.status?'HTTP '+r.status+' · 检查权限/接口':'连接失败'""","""r.ok?'HTTP '+r.status+' · 只读查询成功':r.status?'HTTP '+r.status+' · 需核对权限/接口':'连接失败'"""),
("2026-12-05 已核对存在的接口（","历史接口核对清单（未实时验证，"),
("let i=0,done=0,ok=0;try{const client","let i=0,done=0,ok=0;const targets=groups[scope];for(const table of targets)records.delete('检查 '+table);try{const client"),
("while(i<expected.length&&root.isConnected){const table=expected[i++];","while(i<targets.length&&root.isConnected){const table=targets[i++];"),
("status.textContent='已检查 '+done+'/'+expected.length+'；HTTP 可访问 '+ok;","status.textContent=scope+'：已检查 '+done+'/'+targets.length+'；只读查询成功 '+ok;"),
("for(const [name,r] of [...records].sort((a,b)=>a[0].localeCompare(b[0]))){const row=el('div');","for(const [name,r] of [...records].sort((a,b)=>a[0].localeCompare(b[0]))){if(scope!=='全部'&&(!name.startsWith('检查 ')||!groups[scope].includes(name.slice(3))))continue;const row=el('div');"),
]
for old,new in pairs:
    if s.count(old)!=1:
        raise SystemExit("Source changed; no output written: "+old[:80])
    s=s.replace(old,new,1)
out=p.with_name("index.sql-integration.html")
with out.open("xb") as f:
    f.write(s.encode("utf-8"))
print(out)
