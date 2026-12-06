(() => {
  const script = document.createElement('script');
  script.src = new URL('google-sign-in.js', document.currentScript.src).href;
  document.head.appendChild(script);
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
  window.ndV111MemberReferral=async (root,c,db)=>{
    const ui=node('div',null,'nd-ref-sheet');ui.classList.add('member-referral-sheet');root.replaceChildren(ui);
    const reload=()=>window.ndV111MemberReferral(root,c,db);
    ui.textContent='读取中…';
    try{
      const ctx=await read(db.rpc('nd_pro_beta_customer_context',{p_customer_id:c.id}));
      if(ctx?.member_linked!==true||!ctx.member_id||String(ctx.customer_id)!==String(c.id)){ui.textContent='此资料尚未关联会员账户';return;}
      const id=ctx.member_id;
      const [up,staff,pending,down,waiting]=await Promise.all([
        read(db.from(links).select('created_at,'+join('referrer_member_id')).eq('referred_member_id',id).maybeSingle()),
        read(db.rpc('ndacc_member_staff_referrer',{p_customer_id:c.id})),
        read(db.from(requests).select('id,source:'+memberTable+'!referrer('+person+')').eq('referred',id).eq('status','pending').maybeSingle()),
        tableRows(()=>db.from(links).select(join('referred_member_id')).eq('referrer_member_id',id).order('id')),
        tableRows(()=>db.from(requests).select('id,person:'+memberTable+'!referred('+person+')').eq('referrer',id).eq('status','pending').order('id'))
      ]);
      ui.replaceChildren();const ref=section(ui,'推荐人');
      if(up||staff||ctx.referrer_member_id){
        ref.append(node('strong',up?.person?name(up.person):ctx.referrer_name||staff||'已绑定推荐人'));
        if(up?.created_at)ref.append(node('small','自 '+up.created_at.slice(0,10)));
        rules(section(ui,'邀请佣金类别'),!!staff);
      }else if(pending)ref.append(node('p',name(pending.source)+' · 待审核'));
      else ref.append(action('＋ 添加 '+c.full_name+' 的推荐人',()=>picker(ref,c,id,db,reload)));
      const approved=new Set(down.map(x=>String(x.person?.id)));
      const awaiting=waiting.filter(x=>!approved.has(String(x.person?.id)));
      const group=section(ui,c.full_name+' 推荐的人（'+(down.length+awaiting.length)+'）');
      const add=node('div');group.append(add);
      add.append(action('＋ 添加推荐的人',()=>picker(add,c,id,db,reload,true)));
      for(const row of down)group.append(node('p',name(row.person)));
      for(const row of awaiting)group.append(node('p',name(row.person)+' · 待审核'));
      if(!down.length&&!awaiting.length)group.append(node('p','暂无推荐','ref-empty'));

    }catch(e){showError(ui,e,reload);}
  };
  const originalAdmin=window.nd186ReferralAdmin;
  window.nd186ReferralAdmin=(root,db,options={})=>{
    if(options.alertOnly)return originalAdmin(root,db,options);
    const ui=node('div',null,'nd-ref-sheet');root.replaceChildren(ui);
    let staff=false,pending=true;
    function draw(){
      const output=node('div');
      ui.replaceChildren();
      for(const [labels,flags,set] of [
        [['未审核','已审核'],[pending,!pending],i=>pending=!i],
        [['会员推荐','员工推荐'],[!staff,staff],i=>staff=!!i]
      ]){
        const bar=node('div',null,'ref-tabs');
        labels.forEach((t,i)=>{const b=action(t,()=>{set(i);draw();});b.setAttribute('aria-pressed',flags[i]);bar.append(b);});ui.append(bar);
      }
      ui.append(output);load(output,staff,pending).catch(e=>showError(output,e,draw));
    }
    async function load(out,isStaff,isPending){
      const entries=[];
      out.textContent='读取中…';
      const kind=isStaff?'STAFF':'CUSTOMER';
      const legacy=await pages(async(start,size)=>{
        const data=await read(db.rpc('ndacc_legacy_referral_review_list_v216',{p_referrer_type:kind,p_review_status:isPending?'PENDING_REVIEW':null,p_limit:size,p_offset:start}));
        return data.records;
      }).catch(e=>{entries.legacyError=e;return [];});
      for(const x of legacy){
        if(!isPending&&x.review_status==='PENDING_REVIEW')continue;
        const id=isStaff?x.proposed_employee_id:x.proposed_referrer_member_id;
        entries.push({id,label:x.employee_nickname||x.referrer_member_name||x.original_referrer_name,who:x.referred_member_name||x.original_referred_name,state:x.review_status});
      }
      if(isStaff){
        for(const status of isPending?['pending']:['approved','rejected']){
          const data=await pages((start,size)=>read(db.rpc('ndacc_referral_review_list',{p_status:status,p_limit:size,p_offset:start})),50);
          for(const x of data)entries.push({id:x.employee_id,label:x.inviter_name,who:x.customer_name,state:status,open:()=>window.nd187OpenReview(db,x.id)});
        }
      }else{
        const data=await tableRows(()=>db.from(requests).select('*,source:'+memberTable+'!referrer('+person+'),target:'+memberTable+'!referred('+person+')').in('status',isPending?['pending']:['rejected']).order('id'));
        for(const x of data)entries.push({id:x.referrer,label:name(x.source),who:name(x.target),state:x.status,review:isPending?x:null});
      }
      if(!isPending){
        const table=isStaff?'nd_pro_beta_staff_referrals':links;
        const ref=isStaff?'referrer_employee_id':'referrer_member_id';
        const source=isStaff?'source:employees!referrer_employee_id(name,nickname)':'source:'+memberTable+'!referrer_member_id('+person+')';
        const data=await tableRows(()=>db.from(table).select(ref+','+source+',target:'+memberTable+'!referred_member_id('+person+')').order('id'));
        for(const x of data)entries.push({id:x[ref],label:isStaff?(x.source?.nickname||x.source?.name):name(x.source),who:name(x.target),state:'bound'});
      }
      const groups=new Map();
      for(const x of entries){
        const key=x.id==null?'unmatched:'+x.label:String(x.id);
        if(!groups.has(key))groups.set(key,[]);groups.get(key).push(x);
      }
      out.replaceChildren();
      const accounts=node('details',null,'ref-section');
      accounts.append(node('summary','推荐户口（'+[...groups.keys()].filter(k=>!k.startsWith('unmatched:')).length+'）'));
      out.append(accounts);
      if(entries.legacyError)out.append(node('small','历史推荐记录未能读取 · '+entries.legacyError.message));
      for(const rows of groups.values()){
        const group=node('details');group.append(node('summary',(rows[0].label||'姓名不可见')+(rows[0].id==null?' · 待匹配':'')+'（'+rows.length+'）'));accounts.append(group);
        for(const x of rows){
          const st={pending:'未审核',approved:'已通过',bound:'已绑定',rejected:'已拒绝',PENDING_REVIEW:'历史待审核'}[x.state]||x.state;
          group.append(node('p',(x.who||'未命名')+' · '+st));
          if(x.open&&x.state==='pending')group.append(action('查看审核申请',x.open));
          if(x.review)for(const approve of [true,false])group.append(action(approve?'通过':'拒绝',async()=>{
            if(!confirm('确认'+(approve?'通过':'拒绝')+'该推荐申请？'))return;
            try{await read(db.rpc('ndacc_review_member_referral',{p_request:x.review.id,p_approve:approve}));draw();}
            catch(e){group.append(node('p',e.message));}
          }));
        }
      }
      if(!groups.size)accounts.append(node('p','暂无记录'));
      rules(section(out,'邀请佣金类别'),isStaff);
    }
    draw();
  };
})();

(()=>{const css=document.createElement('style');css.textContent='dialog.nd-member-quick:has(.member-referral-sheet){margin:auto auto 0;width:min(100%,600px);max-width:100%;height:92dvh;max-height:92dvh;box-sizing:border-box;border-radius:24px 24px 0 0;background:#f5f2ee}dialog.nd-member-quick:has(.member-referral-sheet)>header{position:relative;display:flex;align-items:center;justify-content:center;min-height:48px}dialog.nd-member-quick:has(.member-referral-sheet)>header button{position:absolute;left:0;right:auto}.member-referral-sheet .ref-section>p{overflow-wrap:anywhere}.member-referral-sheet .ref-section{border-radius:18px;padding:16px;background:#fff;margin:12px 0}.member-referral-sheet .ref-section h4{margin:0 0 10px}.member-referral-sheet button{min-height:42px;text-align:left;border-radius:12px}.member-referral-sheet .ref-empty{text-align:center;padding:18px;color:#776e65}';document.head.append(css)})();
