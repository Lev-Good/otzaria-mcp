(() => {
  if (document.getElementById("otzaria-guide-host")) return;
  const claude = location.hostname === "claude.ai";
  const host = document.createElement("div");
  host.id = "otzaria-guide-host";
  const shadow = host.attachShadow({mode:"closed"});
  shadow.innerHTML = `
    <style>
      :host{position:fixed;bottom:18px;left:18px;z-index:2147483647;direction:rtl;font:15px/1.5 "Segoe UI",Arial,sans-serif;color:#172b45}
      section{width:290px;background:#fff;border:1px solid #8ba7ca;border-radius:12px;padding:14px;box-shadow:0 4px 18px #0003}
      strong{font-size:17px;color:#214e86} p{margin:8px 0}
      button{font:inherit;cursor:pointer;border:1px solid #9ab0cb;border-radius:6px;background:#f2f6fc;color:#214e86;padding:4px 9px;margin:3px}
      [hidden]{display:none!important}
    </style>
    <section><strong>מדריך אוצריא MCP</strong><p id="step"></p>
    <button id="focus">הצבע על הכפתור</button><button id="hide">הסתר</button></section>
    <button id="show" hidden>מדריך אוצריא</button>`;
  document.documentElement.append(host);
  const section=shadow.querySelector("section"), step=shadow.querySelector("#step");
  const focus=shadow.querySelector("#focus"), show=shadow.querySelector("#show");
  shadow.querySelector("#hide").onclick=()=>{section.hidden=true;show.hidden=false;clearMark();};
  show.onclick=()=>{section.hidden=false;show.hidden=true;scan();};
  let target=null, previous=null, pending=0;
  function clearMark() {
    if (target && previous) {
      target.style.outline=previous.outline;
      target.style.outlineOffset=previous.offset;
    }
    target=null; previous=null;
  }
  function mark(el) {
    if (el === target) return;
    clearMark();
    if (!el || section.hidden) return;
    target=el; previous={outline:el.style.outline,offset:el.style.outlineOffset};
    el.style.outline="3px solid #2878df"; el.style.outlineOffset="3px";
  }
  focus.onclick=()=>{
    if (target) {target.scrollIntoView({block:"center",behavior:"smooth"});target.focus({preventScroll:true});}
  };
  const visible=el=>el.isConnected && el.getClientRects().length && getComputedStyle(el).visibility !== "hidden" && !el.disabled;
  const label=el=>(el.getAttribute("aria-label") || el.getAttribute("title") || el.innerText || "").trim().replace(/\s+/g," ");
  const interactive="button,[role=button],[role=menuitem],[role=option],[role=combobox],input,textarea";
  const controls=()=>Array.from(document.querySelectorAll("button,[role=button],[role=menuitem],[role=option],[role=combobox],nav a,[role=dialog] a")).filter(visible);
  const find=(items,re)=>items.find(el=>re.test(label(el)));
  function inputLabel(el) {
    return [el.getAttribute("placeholder"),el.getAttribute("aria-label"),el.name,
      ...Array.from(el.labels || [],x=>x.innerText)].filter(Boolean).join(" ");
  }
  function scan() {
    pending=0;
    if (section.hidden) return;
    const buttons=controls();
    const inputs=Array.from(document.querySelectorAll("input:not([type=password]):not([type=hidden]),textarea")).filter(visible);
    const url=inputs.find(el=>/server.?url|endpoint|remote.?url|כתובת.*שרת|כתובת.*url/i.test(inputLabel(el)));
    let el=null, text="";
    if (url) {
      if (!url.value.trim()) {
        el=url; text="הדביקו בשדה המסומן את הכתובת האישית מחלון אוצריא MCP.";
      } else {
        const noAuth=find(buttons,/^(no auth(?:entication)?|no sign.in|ללא אימות|ללא כניסה נוספת)$/i);
        const auth=buttons.find(x=>x.getAttribute("role")==="combobox" && /auth|אימות/i.test(label(x)));
        if (noAuth) {el=noAuth;text="בחרו ללא אימות נוסף. הכתובת האישית כוללת מפתח גישה.";}
        else if (auth && !/no auth|no sign.in|ללא אימות/i.test(label(auth))) {
          el=auth;text="פתחו את בחירת האימות ובחרו ללא אימות נוסף, אם האפשרות זמינה.";
        } else {
          el=find(buttons,/^(create as a plugin|add connector|create|add|connect|יצירה|הוסף|הוספה|התחבר)$/i);
          text="בדקו את הפרטים והשלימו את ההוספה באמצעות הכפתור המסומן.";
        }
      }
    } else {
      el=find(buttons,/^(add custom connector|add custom mcp server|add custom connector to.*|הוספת מחבר מותאם|הוסף שרת mcp מותאם)$/i);
      if (el) text="בחרו הוספת מחבר מותאם כדי לפתוח את טופס ההגדרה.";
      else {
        el=find(buttons,claude ? /^connectors$|^מחברים$/i : /^plugins$|^apps$|^תוספים$|^יישומים$/i);
        if (el) text=claude ? "פתחו את רשימת המחברים." : "פתחו את רשימת התוספים ובחרו הוספה.";
        else {
          el=find(buttons,/^settings$|^הגדרות$/i);
          text=el ? "פתחו הגדרות וחפשו את רשימת המחברים או התוספים." :
            "פתחו את הגדרות החשבון וחפשו " + (claude ? "Connectors." : "Plugins → Add custom MCP server.") +
            " האפשרויות תלויות בהרשאות החשבון.";
        }
      }
    }
    if (step.textContent !== text) step.textContent=text;
    focus.hidden=!el;
    mark(el);
  }
  function schedule() { if (!pending) pending=setTimeout(scan,650); }
  new MutationObserver(mutations=>{
    if (mutations.some(m=>!host.contains(m.target) && (
      m.type==="attributes" || (m.target.nodeType===1 && m.target.matches(interactive)) ||
      Array.from(m.addedNodes).some(n=>n.nodeType===1 && (n.matches(interactive) || n.querySelector(interactive)))
    ))) schedule();
  }).observe(document.documentElement,{subtree:true,childList:true,attributes:true,attributeFilter:["aria-expanded","hidden","disabled"]});
  document.addEventListener("input",schedule,true);
  document.addEventListener("click",schedule,true);
  window.addEventListener("popstate",schedule);
  scan();
})();
