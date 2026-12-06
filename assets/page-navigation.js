(() => {
  const trigger=document.getElementById('ndProHamburger');
  if(!trigger)return;
  const style=document.createElement('style');
  style.textContent='body #ndProHamburger.nd-local-back-visible{visibility:hidden!important;pointer-events:none!important}html body #ndProMemberHome#ndProMemberHome:has(#nmhSectionBack) .nmh-top{display:none!important}';
  document.head.appendChild(style);  const content=document.getElementById('ndProContent');
  const localBackSelector=[
   'button[aria-label^="返回"]','button[aria-label="Back" i]',
   '[data-att-back]','[data-home-back]','[data-roster-back]','[data-nd-back]',
   '[data-bm-back]','[data-cback]','[data-hback]','[data-back]','[data-form-back]',
   '[data-v110-back]','[data-v111-back]','[data-mp-back]','[data-staff-back]',
   '[data-stock-home]','[data-staff-home]','[data-withdraw-back]','[data-fine-back]',
   '[data-home-edit-back]','[data-com-back]','[data-prod-back]','[data-svc-back]',
   '[data-bform-back]','[data-exp-back]','[data-nd170-back]','[data-rclose]','[data-nd60-close]',
   '[data-m="back"]','[data-all-back]','#proCrmBack'
  ].join(',');
  function hasLocalBack(){
   return Array.from(content?.querySelectorAll(localBackSelector)||[]).some(button=>
    !button.disabled && button.getClientRects().length>0 && getComputedStyle(button).visibility==='visible');
  }
  function sync(){
    trigger.classList.toggle('nd-local-back-visible',hasLocalBack());
  }
  if(content)new MutationObserver(sync).observe(content,{childList:true,subtree:true,attributes:true,attributeFilter:['hidden','style','class','disabled']});
  window.addEventListener('resize',sync);
  window.addEventListener('pageshow',sync);
  sync();
})();
