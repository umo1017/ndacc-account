(() => {
  for (const name of ['google-sign-in.js', 'page-navigation.js', 'frontdesk.js']) {
    const script = document.createElement('script');
    script.src = new URL(name, document.currentScript.src).href;
    document.head.appendChild(script);
  }
})();
(() => {
  'use strict';
  const memberTable = 'nd_pro_beta_member_master';
  const links = 'nd_pro_beta_member_referrals';
  const requests = 'ndacc_member_referral_requests';
  const person = 'id,full_name,member_code';
  const join = column => 'person:'+memberTable+'!'+links+'_'+column+'_fkey('+person+')';
  const node = (tag, value, cls) => {
    const e = document.createElement(tag);
    if (value != null) e.textContent = value;
    if (cls) e.className = cls;
    return e;
  };
  const action = (label, run) => {
    const b = node('button', label);
    b.type = 'button';
    b.onclick = run;
    return b;
  };
  const name = p => [p?.full_name,p?.member_code].filter(Boolean).join(' · ') || '姓名不可见';
  async function read(query) {
    const r = await query;
    if (r.error) throw Error(r.error.message);
    return r.data;
  }
  async function pages(load, size=100) {
    const all=[];
    for(let start=0;;start+=size) {
      const rows=await load(start,size);
      all.push(...rows);
      if(rows.length<size) return all;
    }
  }
  const tableRows = build => pages((start,size)=>read(build().range(start,start+size-1)));
  function section(parent,title) {
    const box=node('section',null,'ref-section');
    box.append(node('h4',title));
    parent.append(box);
    return box;
  }
  function rules(box,staff) {
    box.append(node('p','会员卡／会员专享／优惠项目 · '+(staff?'5%':'1%')),
               node('p','其他项目 · '+(staff?'10%':'3%')));
  }
  function showError(box,e,retry) {
    box.replaceChildren(node('p','读取或保存失败 · '+e.message),action('重新读取',retry));
  }
  function picker(box,c,id,db,reload,outgoing=false) {
    const input=node('input'),list=node('div');
    input.type='search'; input.placeholder='搜索会员姓名或会员代码';
    box.replaceChildren(input,list,action('取消',reload));
    let seq=0, submitting=false;
    async function search(){
      const n=++seq, q=input.value.trim().replace(/[^\p{L}\p{N} -]/gu,'');
      list.replaceChildren();
      if(!q)return;
      try {
        const data=await read(db.from(memberTable).select(person).eq('is_active',true).neq('id',id)
          .or('full_name.ilike.%'+q+'%,member_code.ilike.%'+q+'%').order('full_name').limit(25));
        if(n!==seq)return;
        for(const p of data) list.append(action(name(p),async()=>{
          if(submitting || n!==seq)return;
          const homeBranch=document.querySelector('[data-nd132-branch]')?.textContent.trim().replace(/\s*⌄$/, '').trim();
          const branch=['Eco Botanic','Nusa Bestari'].includes(homeBranch)?homeBranch:localStorage.getItem('ndBetaHomeBranchV132')||'Eco Botanic';
          if(!['Eco Botanic','Nusa Bestari'].includes(branch)){showError(box,Error('请从当前门店主页进入会员资料'),reload);return;}
          const from=outgoing?c.full_name:name(p),to=outgoing?name(p):c.full_name;
          if(!confirm('提交 '+from+' 为 '+to+' 的固定推荐人，交由另一分行审核？'))return;
          submitting=true;box.querySelectorAll('input,button').forEach(el=>el.disabled=true);
          try{
            const rpc=outgoing?'ndacc_propose_referred_member':'ndacc_propose_member_referral';
            await read(db.rpc(rpc,{p_customer:c.id,[outgoing?'p_referred':'p_referrer']:p.id,p_branch:branch}));
            reload();
          }
          catch(e){
            const msg=/23505|duplicate key|已有推荐人|已有固定推荐人|已有待审核/i.test(e.message)?'这位会员已有推荐人或待审核申请，请重新读取。':e.message;
            showError(box,Error(msg),reload);
          }
        }));
        if(!data.length)list.append(node('p','没有匹配会员'));
      }catch(e){if(n===seq)showError(list,e,search);}
    }
    input.oninput=search;input.focus();
  }
  let balanceEntry=null;
  window.ndV111MemberReferral=async (root,c,db)=>{
    const ui=node('div',null,'nd-ref-sheet');ui.classList.add('member-referral-sheet');root.replaceChildren(ui);
    const nav=node('nav',null,'ref-profile-tabs'),panel=node('div');ui.append(nav,panel);
    let seq=0;
    const tabs=['推荐人',accountTitle(window.nd126Category?.(c)==='employee'?'STAFF':'CUSTOMER')].map((label,i)=>{
      const b=action(label,()=>open(i));nav.append(b);return b;
    });
    async function open(i){
      const ticket=++seq,content=node('div','读取中…');panel.replaceChildren(content);
      tabs.forEach((b,n)=>b.setAttribute('aria-pressed',String(n===i)));
      const reload=()=>open(i);
      try{
        const ctx=await read(db.rpc('nd_pro_beta_customer_context',{p_customer_id:c.id}));
        if(ticket!==seq)return;
        if(!ctx?.member_linked||!ctx.member_id||String(ctx.customer_id)!==String(c.id)){
          content.textContent='此资料尚未关联会员账户';
          if(window.nd126Category?.(c)==='employee')employeeLink(content,c.id,db,reload);
          return;
        }
        const id=ctx.member_id;
        if(i===1){
          const res=await read(db.rpc('ndacc_invite_accounts',{p_kind:'CUSTOMER',p_profile:id}));
          if(ticket!==seq)return;
          tabs[1].textContent=accountTitle(res.kind);
          if(res.unlinked){content.textContent='员工资料待关联';employeeLink(content,c.id,db,reload);return;}
          const account=res.accounts[0];
          if(!account){content.textContent='暂无邀请账户';return;}
          accountDetail(content,account,res.kind);
          if(res.kind!=='STAFF'){
            const add=node('div');content.append(add);
            add.append(action('＋ 添加推荐的人',()=>picker(add,c,id,db,reload,true)));
            const waiting=await tableRows(()=>db.from(requests).select('id,person:'+memberTable+'!referred('+person+')').eq('referrer',id).eq('status','pending').order('id'));
            if(waiting.length){const pendingBox=section(content,'待审核');for(const row of waiting)pendingBox.append(node('p',name(row.person)));}
          }
          return;
        }
        const [up,staff,pending]=await Promise.all([
          read(db.from(links).select('created_at,'+join('referrer_member_id')).eq('referred_member_id',id).maybeSingle()),
          read(db.rpc('ndacc_member_staff_referrer',{p_customer_id:c.id})),
          read(db.from(requests).select('id,source:'+memberTable+'!referrer('+person+')').eq('referred',id).eq('status','pending').maybeSingle())
        ]);
        content.replaceChildren();const ref=section(content,'推荐人');
        if(up||staff||ctx.referrer_member_id){
          ref.append(node('strong',up?.person?name(up.person):ctx.referrer_name||staff||'已绑定推荐人'));
          if(up?.created_at)ref.append(node('small','自 '+up.created_at.slice(0,10)));
        }else if(pending)ref.append(node('p',name(pending.source)+' · 待审核'));
        else ref.append(action('＋ 添加推荐人',()=>picker(ref,c,id,db,reload)));
      }catch(e){showError(content,e,reload);}
    }
    const fromBalance=balanceEntry===String(c.id);balanceEntry=null;
    await open(fromBalance?1:0);
  };
  const money = amount => 'RM '+Number(amount).toFixed(2);
  const accountTitle = kind => kind==='STAFF'?'员工邀请金':'会员邀请金';
  function accountDetail(host,a,kind,back){
    host.replaceChildren();
    if(back)host.append(action('‹ 推荐账户',back));
    const card=section(host,a.name);
    card.append(node('small',accountTitle(kind)+'余额'),node('strong',a.owner==null?'待关联':money(a.total-a.paid),'invite-balance'),
      node('p','累计 '+money(a.total)+'　·　已转出 '+money(a.paid)));
    const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kuala_Lumpur',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
    const todayTotal=a.ledger.filter(row=>row.day===today).reduce((sum,row)=>sum+Math.round(Number(row.amount)*100),0)/100;
    card.append(node('small','今日营业日邀请金 '+money(todayTotal)));
    const people=section(host,'推荐的人 · '+a.people.length);
    for(const person of a.people)people.append(node('p',person||'未命名'));
    if(!a.people.length)people.append(node('small','暂无推荐'));
    const ledger=section(host,'邀请金流水');
    for(const row of a.ledger){
      const line=node('article',null,'invite-line');
      line.append(node('strong',row.person||'顾客'),node('span','＋'+money(row.amount)),node('small',row.day));
      for(const item of row.items||[]){
        line.append(node('p',(item.item_name||'项目')+'　'+money(item.actual_amount)+'　·　邀请金 '+money(item.commission_amount)));
      }
      ledger.append(line);
    }
    for(const row of a.payments)ledger.append(node('p',row.paid_at.slice(0,10)+(row.reference?.startsWith('payroll:')?'　转入 14 号工资　':'　已发　')+money(row.amount)));
    if(!a.ledger.length&&!a.payments.length)ledger.append(node('small','暂无流水'));
  }
  function employeeLink(host,customerId,db,reload){
    const controls=node('div');host.append(controls);
    controls.append(action('关联现有员工',async()=>{
      try{
        const rows=await read(db.rpc('ndacc_link_employee_membership',{p_customer:customerId}));
        const select=node('select');select.setAttribute('aria-label','选择员工');
        const empty=node('option','选择员工');empty.value='';select.append(empty);
        for(const row of rows){const option=node('option',[row.name,row.outlet].filter(Boolean).join(' · '));option.value=row.id;select.append(option);}
        const save=action('确认关联',async()=>{
          if(!select.value)return;
          save.disabled=true;
          try{await read(db.rpc('ndacc_link_employee_membership',{p_customer:customerId,p_employee:Number(select.value)}));reload();}
          catch(e){showError(controls,e,reload);}
        });
        controls.replaceChildren(select,save,action('取消',reload));
      }catch(e){showError(controls,e,reload);}
    }));
  }
  const home=document.getElementById('nmhContent');
  async function updateMemberMetric(){
    const metric=Array.from(home.querySelectorAll('.nmh-rich-metric')).find(el=>el.querySelector('small')?.textContent==='推荐金');
    if(!metric||metric.dataset.inviteAccount)return;
    metric.dataset.inviteAccount='1';
    const label=metric.querySelector('small'),value=metric.querySelector('b');
    const customerId=home.querySelector('.nmh-person [data-nd140-member]')?.dataset.nd140Member;
    value.textContent='—';
    metric.onclick=()=>{balanceEntry=customerId;home.querySelector('[data-nmh-tool="推荐"],[data-nmh-tool="用户推荐"]')?.click();};
    if(!customerId||!window.salaryDb)return;
    try{
      const db=window.salaryDb;
      const ctx=await read(db.rpc('nd_pro_beta_customer_context',{p_customer_id:customerId}));
      if(!ctx?.member_linked||!ctx.member_id||String(ctx.customer_id)!==customerId)return;
      const account=await read(db.rpc('ndacc_invite_accounts',{p_kind:'CUSTOMER',p_profile:ctx.member_id}));
      if(!metric.isConnected)return;
      label.textContent=accountTitle(account.kind);
      value.textContent=account.unlinked?'待关联':money(account.accounts[0].total-account.accounts[0].paid);
    }catch{if(metric.isConnected)value.textContent='暂未读取';}
  }
  if(home){
    new MutationObserver(updateMemberMetric).observe(home,{childList:true,subtree:true});
    updateMemberMetric();
  }
  const originalAdmin=window.nd186ReferralAdmin;
  window.nd186ReferralAdmin=(root,db,options={})=>{
    if(options.alertOnly)return originalAdmin(root,db,options);
    const ui=node('div',null,'nd-ref-sheet');root.replaceChildren(ui);
    let kind='STAFF', pending=false;
    async function draw(){
      ui.replaceChildren();
      for(const [labels,index,select] of [
        [['员工邀请金','会员邀请金'],kind==='STAFF'?0:1,i=>kind=i?'CUSTOMER':'STAFF'],
        [['已审核','未审核'],Number(pending),i=>pending=!!i]
      ]){
        const bar=node('div',null,'ref-tabs');
        labels.forEach((label,i)=>{const b=action(label,()=>{select(i);draw();});b.setAttribute('aria-pressed',String(index===i));bar.append(b);});ui.append(bar);
      }
      const out=node('section','读取中…','invite-list');ui.append(out);
      try{
        const res=await read(db.rpc('ndacc_invite_accounts',{p_kind:kind,p_pending:pending}));
        if(!out.isConnected)return;
        out.replaceChildren();
        for(const a of res.accounts){
          const b=action('',()=>accountDetail(ui,a,res.kind,draw));b.className='invite-account';
          const left=node('span');left.append(node('strong',a.name),node('small','推荐 '+a.people.length+' 人'));
          const right=node('span');right.append(node('small','余额'),node('strong',a.owner==null?'待关联':money(a.total-a.paid)));
          b.append(left,right,node('span','›'));out.append(b);
        }
        if(!res.accounts.length)out.append(node('p',pending?'暂无待审核邀请':'暂无推荐账户'));
      }catch(e){showError(out,e,draw);}
    }
    draw();
  };
  const style=node('style');
  style.textContent='.ref-profile-tabs{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:4px;padding:4px;border-radius:14px;background:#eee8df}.member-referral-sheet .ref-profile-tabs button{width:100%;text-align:center;border:0;border-radius:10px;background:transparent;color:#594735}.member-referral-sheet .ref-profile-tabs button[aria-pressed=true]{background:#66503e;color:white}.invite-list{display:grid;gap:8px}.nd-ref-sheet .invite-account{display:grid!important;grid-template-columns:minmax(0,1fr) auto 12px;align-items:center;gap:12px;width:100%;padding:14px!important;border:1px solid #e5ddd2;border-radius:15px;background:#fffdf9;color:#534637;text-align:left}.invite-account span{min-width:0}.invite-account span:nth-child(2){text-align:right}.invite-account strong,.invite-account small,.invite-balance{display:block;overflow-wrap:anywhere}.invite-account small,.invite-line small{color:#766c61;font-size:12px}.invite-balance{font-size:24px;font-variant-numeric:tabular-nums}.invite-line{display:grid;grid-template-columns:1fr auto;gap:4px;padding:10px 0;border-bottom:1px solid #e7e0d7}.invite-line p,.invite-line small{grid-column:1/-1;margin:0}';
  document.head.append(style);

})();

(()=>{const css=document.createElement('style');css.textContent='dialog.nd-member-quick:has(.member-referral-sheet){margin:auto auto 0;width:min(100%,600px);max-width:100%;height:92dvh;max-height:92dvh;box-sizing:border-box;border-radius:24px 24px 0 0;background:#f5f2ee}dialog.nd-member-quick:has(.member-referral-sheet)>header{position:relative;display:flex;align-items:center;justify-content:center;min-height:48px}dialog.nd-member-quick:has(.member-referral-sheet)>header button{position:absolute;left:0;right:auto}.member-referral-sheet .ref-section>p{overflow-wrap:anywhere}.member-referral-sheet .ref-section{border-radius:18px;padding:16px;background:#fff;margin:12px 0}.member-referral-sheet .ref-section h4{margin:0 0 10px}.member-referral-sheet button{min-height:42px;text-align:left;border-radius:12px}.member-referral-sheet .ref-empty{text-align:center;padding:18px;color:#776e65}';document.head.append(css)})();
