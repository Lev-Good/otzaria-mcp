# חיבור Cloudflare אישי

המתקין מאפשר לבחור קוד משותף או חשבון Cloudflare אישי. במסלול האישי המתקין יוצר בחשבון המשתמש מנהרה, שירות Workers VPC ו־Worker. הבקשות עוברות דרך Cloudflare ומגיעות לשרת במחשב המשתמש. אין שימוש ב־Worker של מנהל המיזם.

המתקין המעודכן נמצא ב־`dist/official-release/Otzaria-Official-Setup.exe`. הוא כולל מדריך שנפתח מהחלון הראשי ומחלון ההגדרה האישית.

## בלי דומיין בבעלותכם

1. פתחו חשבון ב־[Cloudflare](https://dash.cloudflare.com/).
2. ב־Workers & Pages הגדירו את תת־הדומיין של החשבון ב־workers.dev. אם החשבון טרם הוגדר ל־Workers, התחילו יצירת Worker ובחרו שם לחשבון לפי ההנחיות בלוח. [הנחיות Cloudflare](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/).
3. ב־Workers & Pages, תחת Account Details, העתיקו את Account ID. [הנחיות למציאת המזהה](https://developers.cloudflare.com/fundamentals/account/find-account-and-zone-ids/).
4. פתחו [API Tokens](https://dash.cloudflare.com/profile/api-tokens), לחצו Create Token ואז Create Custom Token. בחרו את החשבון שלכם בלבד והעניקו Workers Scripts Write או Workers Admin, Cloudflare Tunnel Write ו־Connectivity Directory Admin. שמות ההרשאות עשויים להשתנות בלוח. [מדריך Cloudflare לאסימונים](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/).
5. העתיקו את האסימון כשהוא מוצג. במתקין לחצו הגדרת Cloudflare אישי, הזינו Account ID ואסימון API והשאירו את שני שדות הדומיין ריקים. לחצו צור חיבור בחשבון שלי.
6. המתינו להשלמת ההקמה. העתיקו את כתובת החיבור האישית והוסיפו אותה למחבר ב־[Claude](https://claude.ai/settings/connectors) או ב־[ChatGPT](https://chatgpt.com/plugins), אם האפשרות זמינה בחשבון.

כתובת workers.dev נשארת קבועה כל עוד ה־Worker ושם החשבון נשמרים. Cloudflare ממליצה על דומיין מותאם ליישומי ייצור. Workers VPC נמצא בבטא ותנאיו עשויים להשתנות. [תיעוד Workers VPC](https://developers.cloudflare.com/workers-vpc/get-started/).

## עם דומיין

1. הוסיפו את הדומיין ל־Cloudflare וודאו שהאזור פעיל באותו חשבון. בחרו שם מארח פנוי כגון `otzaria.example.com`. המתקין מבקש לשייך אותו ל־Worker. אל תבחרו שם שכבר משמש אתר או שירות.
2. בדף Overview של הדומיין העתיקו את Zone ID. הגדירו workers.dev וצרו אסימון עם ההרשאות לעיל.
3. במתקין פתחו הגדרת Cloudflare אישי. הזינו Account ID, אסימון, שם מארח מלא ו־Zone ID. לחצו צור חיבור בחשבון שלי.
4. לאחר אישור Cloudflare והנפקת התעודה העתיקו את כתובת החיבור מהמתקין. הוראות החיבור לצ׳אט זהות למסלול הקודם. [דומיינים מותאמים ל־Workers](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/).

## אבטחה ותחזוקה

אסימון ה־API נשלח ישירות מיישום Windows ל־Cloudflare לצורך יצירת המשאבים. המתקין אינו שומר אותו. אפשר לבטל אותו בלוח לאחר הצלחה. פרטי החיבור נשמרים במחשב באמצעות DPAPI של משתמש Windows. שמרו את כתובת הצ׳אט בסוד.

המסלול יוצר משאבים בחשבון Cloudflare שלכם. בדקו את המכסות והתמחור בחשבון. מעבר בין מסלולים אינו מוחק משאבים קיימים. לפני הסרה ודאו שהמשאב שייך לחיבור הזה. לאחר כשל המתקין מציג את שם המשאבים ומזהים זמינים לבדיקה בלוח. בדקו אותם לפני ניסיון חוזר כדי למנוע יצירת כפילויות.

בלי חשבון אישי או דומיין, מנהרה מהירה של Cloudflare נותנת כתובת זמנית בלבד. המתקין אינו משתמש בה. [תיעוד מנהרות מהירות](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/).

## מצב הבדיקות

הבנייה המקומית, בדיקות Worker, בדיקות ההקמה מול API מדומה ובדיקות משאבי המתקין נבדקו. נדרשת בדיקת הקמה ראשונה בחשבון Cloudflare אמיתי, כולל אימות חיבור Claude או ChatGPT. לא נוצרו משאבים בענן במסגרת הבדיקות המקומיות.
