async function mountGoogleSignIn(){
 const original=document.getElementById('googleLogin');
 if(!original)return;
 original.onclick=null;
 const db=window.salaryDb;
 const authMessage=text=>{document.getElementById('authMsg').textContent=text};
 const host=document.createElement('div');
 host.style.display='flex';host.style.justifyContent='center';
 const notifyError=()=>{authMessage('Google 登录按钮加载失败，请点击重试',true)};
 original.disabled=true;
 try{
  if(!window.google?.accounts?.id)await new Promise((resolve,reject)=>{
   const script=document.createElement('script');script.src='https://accounts.google.com/gsi/client';
   script.onload=resolve;script.onerror=reject;document.head.appendChild(script);
  });
  const nonce=Array.from(crypto.getRandomValues(new Uint8Array(32)),b=>b.toString(16).padStart(2,'0')).join('');
  const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(nonce));
  const hash=Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('');
  google.accounts.id.initialize({client_id:'30806927043-s1r1dpbro0mo9tlmbja0git1phm5iqjg.apps.googleusercontent.com',nonce:hash,ux_mode:'popup',auto_select:false,callback:async response=>{
   try{
    const {data,error}=await db.auth.signInWithIdToken({provider:'google',token:response.credential,nonce});
    if(error||!data.session)throw Error('Google 登录未完成，请重试');
    location.reload();
   }catch(e){authMessage(e.message,true);}
  }});
  original.after(host);
  google.accounts.id.renderButton(host,{theme:'outline',size:'large',width:Math.min(340,document.documentElement.clientWidth-64)});
  original.style.setProperty('display','none','important');
 }catch{host.remove();original.disabled=false;original.onclick=mountGoogleSignIn;notifyError()}
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mountGoogleSignIn,{once:true});else void mountGoogleSignIn();
