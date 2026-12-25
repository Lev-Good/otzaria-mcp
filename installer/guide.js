(() => {
  if (document.getElementById("otzaria-guide")) return;
  const host = location.hostname;
  let minimized = false;
  const box = document.createElement("aside");
  box.id = "otzaria-guide";
  box.style.cssText = "position:fixed;bottom:18px;left:18px;z-index:2147483647;width:300px;background:#fff;color:#172033;border:2px solid #2759a0;border-radius:12px;box-shadow:0 4px 20px #0004;font:15px/1.55 Arial,sans-serif;direction:rtl;text-align:right;padding:14px";
  const title = document.createElement("strong");
  title.textContent = "מדריך אוצריא MCP";
  const toggle = document.createElement("button");
  toggle.textContent = "מזער";
  toggle.style.cssText = "float:left;background:#e8efff;color:#172033;border:0;border-radius:5px;padding:4px 9px;cursor:pointer";
  const body = document.createElement("div");
  const list = document.createElement("ol");
  list.style.cssText = "padding-right:22px;margin:8px 0";
  body.append(list);
  const texts = host === "dash.cloudflare.com" ? [
    "פתחו Workers & Pages והגדירו תת־דומיין workers.dev אם תתבקשו.",
    "העתיקו Account ID מלוח הבקרה והדביקו במתקין.",
    "פתחו My Profile → API Tokens → Create Token → Custom token.",
    "בחרו הרשאת Workers Scripts Edit לחשבון שלכם בלבד. צרו את הטוקן והדביקו במתקין. שמרו בסוד."
  ] : host === "claude.ai" ? [
    "פתחו Settings → Connectors.",
    "בחרו Add custom connector והדביקו את כתובת /mcp שהציג המתקין.",
    "בחרו ללא אימות נוסף אם האפשרות זמינה. הכתובת שהדבקתם כוללת מפתח סודי.",
    "הוסיפו את החיבור והפעילו בשיחה."
  ] : [
    "פתחו Plugins ובחרו + → Add custom MCP server.",
    "הדביקו את כתובת /mcp שהציג המתקין.",
    "הגדירו אימות אם הממשק תומך במפתח Bearer. אם מוצעות רק No auth ו־OAuth, נדרשת התאמת אימות לשרת.",
    "צרו את החיבור ובדקו שהכלים מופיעים. הפעילו אותו בשיחה."
  ];
  for (const text of texts) {
    const li = document.createElement("li");
    li.textContent = text;
    list.append(li);
  }
  const note = document.createElement("small");
  note.textContent = "ההנחיות תלויות בגרסת האתר ובהרשאות החשבון. התוסף אינו קורא שדות או שולח מידע.";
  body.append(note);
  const live = document.createElement("p");
  live.style.cssText = "background:#e8efff;padding:8px;border-radius:6px;margin:8px 0";
  body.prepend(live);
  const rules = host === "dash.cloudflare.com" ? [
    ["Create Token", "בחרו Create Token כדי להתחיל יצירת מפתח API."],
    ["Get started", "אם אתם בדף Workers, בחרו Get started להגדרת workers.dev."],
    ["Continue to summary", "בדקו שההרשאה מוגבלת לחשבון שלכם ואז המשיכו."],
    ["Create Token", "לאחר בדיקת ההרשאות, צרו את הטוקן ושמרו אותו בסוד."]
  ] : host === "claude.ai" ? [
    ["Add custom connector", "בחרו Add custom connector והדביקו את כתובת MCP הסודית."],
    ["Add custom integration", "בחרו להוספת חיבור מותאם והדביקו את כתובת MCP."],
    ["Connect", "אם הוספתם את החיבור, לחצו Connect כדי להפעילו."]
  ] : [
    ["Add custom MCP server", "בחרו Add custom MCP server והדביקו את כתובת MCP הסודית."],
    ["Create as a plugin", "בדקו את הכתובת והאימות, ואשרו יצירה אם אתם סומכים על החיבור."]
  ];
  let marked;
  function updateHint() {
    if (marked) { marked.style.outline = marked.dataset.otzariaOldOutline || ""; marked = null; }
    live.textContent = "בחרו את השלב המתאים ברשימה למעלה.";
    const buttons = [...document.querySelectorAll("button, [role=button]")].filter(
      el => !box.contains(el) && el.getClientRects().length && !el.disabled
    );
    for (const [label, hint] of rules) {
      const match = buttons.find(el => el.textContent.trim() === label);
      if (match) {
        marked = match;
        match.dataset.otzariaOldOutline = match.style.outline;
        match.style.outline = "3px solid #3975d5";
        live.textContent = hint;
        break;
      }
    }
  }
  updateHint();
  setInterval(updateHint, 1500);
  toggle.onclick = () => {
    minimized = !minimized;
    body.hidden = minimized;
    toggle.textContent = minimized ? "הרחב" : "מזער";
    box.style.width = minimized ? "190px" : "300px";
  };
  box.append(toggle, title, body);
  document.documentElement.append(box);
})();
