(()=>{
 'use strict';
 const titles={quote:'报价表',delivery:'配送',wait:'等待队列'};
 const states={new:'新订单',pickup:'待取件',collected:'已取件',transit:'配送中',delivered:'已送达',cancelled:'已取消',returned:'已退回寄件人',waiting:'等候中',served:'已安排服务'};
 const steps={new:['pickup','cancelled'],pickup:['collected','cancelled'],collected:['transit','returned'],transit:['delivered','returned'],waiting:['served','cancelled']};
 const element=(tag,text='',parent)=>{const e=document.createElement(tag);e.textContent=text;if(parent)parent.append(e);return e};
 const db=()=>window.salaryDb;
 async function read(q){const {data,error}=await q;if(error)throw Error(error.message);return data}
 function open(kind){
  const dlg=element('dialog');dlg.className='nd-desk';document.body.append(dlg);dlg.addEventListener('close',()=>dlg.remove());dlg.showModal();
  const head=element('header','',dlg),back=element('button','‹',head);back.setAttribute('aria-label','返回');element('strong',titles[kind],head);
  const branch=element('select','',head);branch.setAttribute('aria-label','分行');for(const b of ['Eco Botanic','Nusa Bestari'])branch.add(new Option(b,b));
  if(document.querySelector('[data-nd132-branch]')?.textContent.includes('Nusa'))branch.value='Nusa Bestari';
  const body=element('main','',dlg),msg=element('p','',dlg);msg.setAttribute('role','status');
  let gen=0,filter='',term='',detail=false;
  function btn(parent,label,fn){const b=element('button',label,parent);b.onclick=async()=>{b.disabled=true;msg.textContent='';try{await fn()}catch(e){msg.textContent=e.message}finally{b.disabled=false}};return b}
  function start(sub){gen++;detail=sub;body.replaceChildren();msg.textContent='';return gen}
  function input(label,parent=body,type='text'){const box=element('label',label,parent),i=element('input','',box);i.type=type;return i}
  function picker(label,table,cols,key,choose,extra=q=>q){
   const q=input(label),results=element('div','',body);let v=0;
   q.oninput=async()=>{const t=++v;choose(null);results.replaceChildren();const value=q.value.trim();if(!value)return;
    try{const list=await read(extra(db().from(table).select(cols)).ilike(key,'%'+value+'%').order(key).limit(20));if(t!==v)return;
     for(const x of list)btn(results,[x[key],x.member_code].filter(Boolean).join(' · '),()=>{q.value=x[key];results.replaceChildren();choose(x)});
     if(!list.length)element('small','没有匹配记录',results);
    }catch(e){if(t===v)msg.textContent=e.message}}
  }
  async function rows(build){let all=[];for(let i=0;;i+=200){const part=await read(build().range(i,i+199));all.push(...part);if(part.length<200)return all}}
  async function outlet(){const x=await read(db().from('daily_outlets').select('id').eq('name',branch.value).single());return x.id}
  async function list(){
   const t=start(false);
   let data;
   if(kind==='quote'){const id=await outlet();data=await rows(()=>db().from('ndacc_quotation_drafts_v1').select('id,quote_date,notes,person:nd_pro_beta_member_master(full_name),items:ndacc_quotation_draft_items_v1(description,quantity,unit_price,unit_discount,line_total)').eq('outlet_id',id).order('quote_date',{ascending:false}).order('id'))}
   else data=await rows(()=>db().from('ndacc_frontdesk_tasks').select('*').eq('kind',kind).eq('branch',branch.value).order('created_at',{ascending:kind==='wait'}).order('id'));
   if(t!==gen)return;
   const search=input('搜索');search.value=term;
   const toolbar=element('div','',body);btn(toolbar,{quote:'新增报价',delivery:'添加配送',wait:'加入等候区'}[kind],form);
   const listBox=element('section','',body);
   function paint(){listBox.replaceChildren();const found=data.filter(x=>[x.customer_name,x.description,x.person?.full_name,x.notes,x.address].some(y=>String(y||'').toLowerCase().includes(term.toLowerCase())));
    if(kind!=='quote'){const opts=kind==='delivery'?['','new','pickup','collected','transit','delivered','cancelled','returned']:['waiting','served','cancelled'];const tabs=element('div','',listBox);tabs.className='desk-status';
     for(const s of opts){const b=btn(tabs,(states[s]||'全部订单')+'　'+found.filter(x=>!s||x.status===s).length,()=>{filter=s;paint()});b.setAttribute('aria-pressed',String(s===filter))}}
    const visible=found.filter(x=>kind==='quote'||!filter||x.status===filter);
    if(!visible.length)element('p','暂无记录',listBox);
    for(const x of visible){const box=element('article','',listBox);element('strong',x.customer_name||x.person?.full_name||'会员',box);
     if(kind==='quote'){element('small',x.quote_date.slice(0,10)+' · RM '+x.items.reduce((n,i)=>n+Number(i.line_total),0).toFixed(2),box);for(const i of x.items)element('p',i.description+' × '+i.quantity+'　RM '+i.line_total,box);if(x.notes)element('p',x.notes,box)}
     else{element('small',states[x.status]+' · '+new Date(x.created_at).toLocaleString('zh-MY',{timeZone:'Asia/Kuala_Lumpur'}),box);element('p',x.description,box);if(x.address)element('p',x.address,box);for(const s of steps[x.status]||[])btn(box,states[s],async()=>{await read(db().rpc('ndacc_frontdesk_save',{p_id:x.id,p_kind:kind,p_branch:branch.value,p_customer:null,p_name:null,p_detail:null,p_expected:x.status,p_next:s}));await list()})}
    }}
   search.oninput=()=>{term=search.value;paint()};paint()
  }
  function form(){start(true);let person,item;const items=[];const id=crypto.randomUUID();
   if(kind==='quote')picker('搜索会员','nd_pro_beta_member_master','id,full_name,member_code','full_name',x=>person=x,q=>q.eq('is_active',true));
   else {
    let preview;
    picker('搜索会员','nd_pro_beta_customers','id,full_name','full_name',async x=>{
     person=x;if(!preview)return;preview.textContent='';
     if(!x)return;
     try{const a=await read(db().from('nd_pro_beta_customer_profiles').select('address_line1,address_line2,postcode,city,state,country').eq('customer_id',x.id).maybeSingle());
      if(person?.id===x.id)preview.textContent=a?.address_line1?[a.address_line1,a.address_line2,a.postcode,a.city,a.state,a.country].filter(Boolean).join(' '):'请先在会员资料卡填写配送地址';
     }catch(e){if(person?.id===x.id)preview.textContent=e.message}
    });
    if(kind==='delivery')preview=element('p','',body);
   }
   const walk=kind==='wait'?input('或填写到店顾客姓名'):null;
   if(kind==='quote'){
    picker('搜索项目','nd_pro_beta_catalog_items','id,name,price','name',x=>item=x,q=>q.eq('is_active',true));
    const qty=input('数量',body,'number');qty.value='1';qty.min='1';const lines=element('section','',body);
    btn(body,'加入项目',()=>{const n=Number(qty.value);if(!item||!Number.isInteger(n)||n<1)throw Error('请选择项目并填写数量');const line={catalog_item_id:item.id,description:item.name,quantity:n,unit_price:Number(item.price),unit_discount:0};items.push(line);const row=element('p',item.name+' × '+n+'　RM '+(line.unit_price*n).toFixed(2),lines);btn(row,'移除',()=>{items.splice(items.indexOf(line),1);row.remove()})});
   }
   const note=input(kind==='quote'?'备注':kind==='wait'?'等候的护理项目':'配送物品');
   btn(body,'保存',async()=>{if(kind==='quote'){if(!person||!items.length)throw Error('请选择会员并加入项目');await read(db().rpc('ndacc_save_quotation_draft_v1',{p_member_id:person.id,p_outlet_id:await outlet(),p_quote_date:new Date().toISOString(),p_notes:note.value,p_items:items,p_quotation_id:null}))}
    else {if(!person&&!walk?.value.trim())throw Error('请选择会员或填写顾客姓名');if(!note.value.trim())throw Error('请填写项目');await read(db().rpc('ndacc_frontdesk_save',{p_id:id,p_kind:kind,p_branch:branch.value,p_customer:person?.id||null,p_name:walk?.value||null,p_detail:note.value.trim()}))}
    filter=kind==='wait'?'waiting':'';term='';await list()})
  }
  filter=kind==='wait'?'waiting':'';const refresh=()=>list().catch(e=>msg.textContent=e.message);back.onclick=()=>detail?refresh():dlg.close();branch.onchange=refresh;refresh()
 }
 function mount(){const grid=document.querySelector('.ndp-home .ndp-quick');if(!grid)return;
  const hiddenRoutes=['route_data_group','route_catalog_group','route_room_calendar','route_hours'];
  for(const key of hiddenRoutes)grid.querySelector('[data-quick="'+key+'"]')?.remove();
  if(grid.querySelector('[data-desk]'))return;for(const [k,title] of Object.entries(titles)){const b=element('button','',grid);b.className='ndp-tool';b.dataset.desk=k;const glyph=element('span',{quote:'≡',delivery:'↗',wait:'◷'}[k],b);glyph.className='ndp-icon';element('strong',title,b);b.onclick=()=>open(k)}}
 const css=element('style');css.textContent='.nd-desk{box-sizing:border-box;width:min(96vw,580px);max-height:90dvh;border:1px solid #ddd2c5;border-radius:20px;padding:16px;color:#493a2e;background:#faf8f4}.nd-desk::backdrop{background:#30282066}.nd-desk header,.nd-desk .desk-status{display:flex;align-items:center;gap:8px;flex-wrap:wrap}.nd-desk header{justify-content:space-between}.nd-desk button,.nd-desk select,.nd-desk input{border:1px solid #d8cdbf;background:white;color:inherit;border-radius:9px;padding:9px;margin:3px}.nd-desk label,.nd-desk small{display:block;margin:8px 0}.nd-desk label input{display:block;width:95%}.nd-desk article{background:white;padding:12px;margin:8px 0;border-radius:12px}.nd-desk [aria-pressed=true]{background:#66503e;color:white}';document.head.append(css);
 const root=document.getElementById('ndProContent');if(root){new MutationObserver(mount).observe(root,{childList:true,subtree:true});mount()}
})();

// Keep membership cards under Custom; the catalogue name already includes its duration.
(() => {
 const style=document.createElement('style');
 style.textContent=`@layer ndMembershipMenu {
  .nd-benefit-editor:has([data-benefit-value="discountPercent"]) .nd-benefit-editor-section:has([data-benefit-value="credits"]),
  .nd-benefit-editor:has([data-benefit-value="discountPercent"]) .nd-benefit-editor-section:has([data-benefit-add]) {display:none!important}

  #ndProAppointmentSale .nd-sale-stage-menu .nd-sale-type-tabs [data-sale-cat="member_card"],
  #ndProAppointmentSale .nd-sale-stage-menu .nd-sale-product-info .nd174-duration {display:none!important}
  #ndProAppointmentSale .nd-sale-stage-menu .nd174-card-series .nd-sale-product-info strong {
    display:block!important;-webkit-line-clamp:unset!important;white-space:normal!important;
    max-height:none!important;height:auto!important;overflow:visible!important;overflow-wrap:anywhere;
  }
  #ndProAppointmentSale .nd-sale-stage-menu .nd174-card-series .nd-sale-product,
  #ndProAppointmentSale .nd-sale-stage-menu .nd174-card-series .nd-sale-product-info {height:auto!important;max-height:none!important}
 }`;
 document.head.append(style);
})();

(()=>{
 const catalogue={"1972755": ["OPENING PROMO-TOPUP RM1,000 FREE RM500", "开业分期", "分期"], "1972754": ["OPENING PROMO-TOPUP RM3,000 FREE RM2,000", "开业分期", "分期"], "1972753": ["OPENING PROMO-TOPUP RM5,000 FREE RM3,000", "开业分期", "分期"], "1972752": ["OPENING PROMO-TOPUP RM50,000 FREE RM50,000", "开业分期", "分期"], "1972751": ["OPENING PROMO-TOPUP RM10,000 FREE RM5,000", "开业分期", "分期"], "1972750": ["NEW YEAR-TOPUP RM3,000 FREE RM2,000", "节日分期", "分期"], "1972749": ["NEW YEAR-TOPUP RM1,000 FREE RM500", "节日分期", "分期"], "1972748": ["NEW YEAR-TOPUP RM500 FREE RM100", "节日分期", "分期"], "1972747": ["CHRISTMAS-TOPUP RM3,000 FREE RM2,000", "节日分期", "分期"], "1972746": ["CHRISTMAS-TOPUP RM1,000 FREE RM500", "节日分期", "分期"], "1972745": ["CHRISTMAS-TOPUP RM500 FREE RM100", "节日分期", "分期"], "1972744": ["SPECIAL PROMO-TOPUP RM2,000 FREE RM500", "优惠分期", "分期"], "1972743": ["SPECIAL PROMO-TOPUP RM1,000 FREE RM300", "优惠分期", "分期"], "1972742": ["SPECIAL PROMO-TOPUP RM500 FREE RM50", "优惠分期", "分期"], "1972741": ["TOP UP RM10,000 FREE RM2,500", "正常分期", "分期"], "1972740": ["TOP UP RM5,000 FREE RM1,000", "正常分期", "分期"], "1972739": ["TOP UP RM3,000 FREE RM500", "正常分期", "分期"], "1972738": ["TOP UP RM2,000 FREE RM250", "正常分期", "分期"], "1972737": ["TOP UP RM1,000 FREE RM100", "正常分期", "分期"], "1972736": ["OPENING PROMO-TOPUP RM1,000 FREE RM500", "开业", "普通"], "1972735": ["OPENING PROMO-TOPUP RM3,000 FREE RM2,000", "开业", "普通"], "1972734": ["NEW YEAR-TOPUP RM500 FREE RM100", "节日", "普通"], "1972733": ["CHRISTMAS-TOPUP RM500 FREE RM100", "节日", "普通"], "1972732": ["SPECIAL PROMO-TOPUP RM2,000 FREE RM500", "优惠", "普通"], "1972731": ["SPECIAL PROMO-TOPUP RM1,000 FREE RM300", "优惠", "普通"], "1972730": ["SPECIAL PROMO-TOPUP RM500 FREE RM50", "优惠", "普通"], "1972729": ["OPENING PROMO-TOPUP RM5,000 FREE RM3,000", "开业", "普通"], "1972728": ["OPENING PROMO-TOPUP RM50,000 FREE RM50,000", "开业", "普通"], "1972727": ["OPENING PROMO-TOPUP RM10,000 FREE RM5,000", "开业", "普通"], "1972726": ["NEW YEAR-TOPUP RM3,000 FREE RM2,000", "节日", "普通"], "1972725": ["NEW YEAR-TOPUP RM1,000 FREE RM500", "节日", "普通"], "1972724": ["CHRISTMAS-TOPUP RM3,000 FREE RM2,000", "节日", "普通"], "1972723": ["CHRISTMAS-TOPUP RM1,000 FREE RM500", "节日", "普通"], "1972721": ["TOP UP RM10,000 FREE RM2,500", "正常", "普通"], "1972720": ["TOP UP RM5,000 FREE RM1,000", "正常", "普通"], "1972719": ["TOP UP RM3,000 FREE RM500", "正常", "普通"], "1972718": ["TOP UP RM2,000 FREE RM250", "正常", "普通"], "1967454": ["TOP UP RM1,000 FREE RM100", "正常", "普通"]};
 function campaign(name,folder){
  for(const [pattern,label] of [[/圣诞|聖誕|christmas/i,'圣诞活动'],[/新年|春节|new year/i,'新年活动'],[/开业|opening/i,'开业活动'],[/中秋|mid.autumn/i,'中秋活动'],[/促销|优惠|special promo/i,'优惠活动']]){
   if(pattern.test(name+' '+folder))return label;
  }
  return /正常|普通|top\s*up/i.test(folder+' '+name)?'常规储值':folder||'其他储值';
 }
 function organize(panel){
  const groups=new Map();
  for(const b of panel.querySelectorAll('[data-sale-add]')){
   const id=b.dataset.saleAdd,meta=catalogue[id.replace(/^csv:recharge:/,'')];
   const title=meta?campaign(meta[0],meta[1]):id==='nd:credit:custom'?'自定义充值':'其他储值';
   if(!groups.has(title))groups.set(title,new Map());
   const offers=groups.get(title),info=b.querySelector('.nd-sale-product-info');
   const key=meta?[info?.querySelector('strong')?.textContent,info?.querySelector('small')?.textContent].join('|'):id;
   if(!offers.has(key))offers.set(key,[]);
   offers.get(key).push({b,meta});
  }
  const result=document.createDocumentFragment();
  for(const [title,offers] of groups){
   const section=document.createElement('section');section.className=panel.className;section.dataset.creditCampaign=title;
   const h=document.createElement('h4');h.textContent=title;section.append(h);
   const row=document.createElement('div');row.className='nd-product-series-row';section.append(row);
   for(const entries of offers.values()){
    if(entries.length===1){row.append(entries[0].b);continue;}
    const group=document.createElement('details'),summary=document.createElement('summary');
    for(const tag of ['strong','small'])summary.append(entries[0].b.querySelector(tag).cloneNode(true));
    group.append(summary);row.append(group);
    for(const {b,meta} of entries){
     const info=b.querySelector('.nd-sale-product-info');info.textContent=meta[2];
     b.setAttribute('aria-label',summary.textContent+' · '+meta[2]);group.append(b);
    }
   }
   result.append(section);
  }
  if(groups.size)panel.replaceWith(result);
 }
 let selectedVisits='3 次';
 // Imported packages whose title and folder omit visits. Quantities come from the voucher lines.
 const importedVisits={1840847:2,1815537:13,1810759:1,1742065:48,1675977:1};
 function organizeVouchers(grid){
  const oldTabs=grid.querySelector('.nd-voucher-subcategories:not([data-count-filter])');
  if(!oldTabs)return;
  const cards=[...grid.querySelectorAll('.nd-voucher-visit-option,[data-sale-add="nd:treatment:custom"]')];
  if(!cards.length)return;
  const panels=new Set(),groups=new Map();
  for(const card of cards){
   const panel=card.closest('.nd-product-series');
   if(panel)panels.add(panel);
   const label=card.querySelector('.nd-voucher-visit-count');
   const count=Number(label?.textContent.match(/^(\d+)\s*次$/)?.[1])||importedVisits[card.dataset.saleAdd.split(':').pop()];
   const group=count?count+' 次':label?'未标注次数':'自定义';
   if(label)label.textContent=group;
   if(!groups.has(group))groups.set(group,[]);
   groups.get(group).push(card);
  }
  const names=[...groups.keys()].sort((a,b)=>(parseInt(a)||Infinity)-(parseInt(b)||Infinity));
  const nav=document.createElement('nav');
  nav.className=oldTabs.className;nav.dataset.countFilter='';nav.setAttribute('aria-label','配套次数');
  const section=document.createElement('section');section.className='nd-product-series nd-sale-time-series';section.dataset.visitCards='';
  const row=document.createElement('div');row.className='nd-product-series-row';section.append(row);
  oldTabs.replaceWith(nav,section);
  for(const card of cards)row.append(card);
  for(const panel of panels)if(!panel.querySelector('[data-sale-add]'))panel.remove();
  function select(name){
   selectedVisits=name;
   for(const tab of nav.children){const active=tab.textContent===name;tab.classList.toggle('active',active);tab.setAttribute('aria-pressed',String(active));}
   for(const [key,items] of groups)for(const item of items)item.hidden=key!==name;
  }
  for(const name of names){
   const tab=document.createElement('button');tab.type='button';tab.textContent=name;
   tab.onclick=()=>select(name);nav.append(tab);
  }
  select(groups.has(selectedVisits)?selectedVisits:names[0]);
 }
 function refresh(){
  const modal=document.getElementById('ndProAppointmentSale');if(!modal)return;
  for(const grid of modal.querySelectorAll('.nd-sale-products'))organizeVouchers(grid);
  for(const field of modal.querySelectorAll('.nd41-detail > .nd41-field')){
   if(field.firstElementChild?.textContent==='兑换方式')field.remove();
  }
  for(const panel of modal.querySelectorAll('.nd-sale-products .nd-product-series:not([data-credit-campaign])')){
   if(panel.querySelector('h4')?.textContent==='CREDIT · 充值方案')organize(panel);
  }
 }
 const style=document.createElement('style');
 style.textContent='@layer ndItemDetail{#ndProAppointmentSale .nd41-detail :is(.nd46-discount,.nd46-fees,[data-nd41-action$=":divide"]){display:none!important}#ndProAppointmentSale [data-credit-campaign]{grid-column:1/-1;width:100%}#ndProAppointmentSale [data-credit-campaign] details{background:#fffdfa;border:1px solid #ded2c2;padding:12px;border-radius:12px;flex:0 0 auto}#ndProAppointmentSale [data-credit-campaign] summary{cursor:pointer;font-weight:650}#ndProAppointmentSale [data-credit-campaign] details button{min-height:36px!important;height:auto!important;margin-top:5px}}';document.head.append(style);
 style.textContent+=`@layer ndMenuCards {
 #ndProAppointmentSale :is([data-credit-campaign],[data-visit-cards]){width:100%!important;min-width:0!important;box-sizing:border-box!important;grid-column:1/-1}
 #ndProAppointmentSale .nd-sale-stage-menu .nd-product-series-row{display:grid!important;grid-template-columns:repeat(auto-fit,minmax(min(138px,100%),1fr))!important;grid-auto-rows:auto!important;grid-auto-flow:row!important;width:100%!important;gap:8px!important;overflow:visible!important;touch-action:pan-y!important;box-sizing:border-box!important}
 #ndProAppointmentSale .nd-product-series-row :is(.nd-sale-product,details,summary,.nd-sale-product-info){box-sizing:border-box!important;min-width:0!important;width:100%!important;max-width:100%!important;text-align:center!important;white-space:normal!important;overflow-wrap:anywhere!important}
 #ndProAppointmentSale .nd-product-series-row :is(.nd-sale-product,.nd-sale-product-info,summary){display:flex!important;align-items:center!important;justify-content:center!important;flex-direction:column!important;height:auto!important;max-height:none!important}
 #ndProAppointmentSale .nd-product-series-row :is(.nd-sale-product,summary){min-height:76px!important}
 #ndProAppointmentSale [data-credit-campaign] details{padding:6px!important;align-self:stretch}
 #ndProAppointmentSale [data-credit-campaign] summary{gap:5px!important;list-style:none}
 #ndProAppointmentSale [data-credit-campaign] summary::-webkit-details-marker{display:none}
 #ndProAppointmentSale [data-credit-campaign] details button{min-height:40px!important}
 #ndProAppointmentSale [data-visit-cards] .nd-sale-product[hidden]{display:none!important}
 #ndProAppointmentSale [data-count-filter]{grid-column:1/-1}
 }`;
 new MutationObserver(changes=>{if(changes.some(c=>c.target.closest?.('#ndProAppointmentSale')||Array.from(c.addedNodes).some(n=>n.id==='ndProAppointmentSale')))refresh()}).observe(document.body,{childList:true,subtree:true});refresh();
})();
