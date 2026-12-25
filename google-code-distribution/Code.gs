// Bound to a private Google spreadsheet. Import shared-codes-private.csv
// into a tab named Codes before running setup.
const TAB = 'Codes';

function setup() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const sheet = ss.getSheetByName(TAB);
  if (!sheet || sheet.getLastRow() < 2) throw new Error('Import the CSV into Codes first.');
  const rows = sheet.getRange(1, 1, sheet.getLastRow(), 2).getDisplayValues();
  if (rows[0][0] !== 'id' || rows[0][1] !== 'code') throw new Error('Expected id,code headers.');
  const codes = rows.slice(1).map(r => r[1].trim());
  if (codes.some(c => !c) || new Set(codes).size !== codes.length) throw new Error('Empty or duplicate codes.');
  sheet.getRange(1, 3, 1, 3).setValues([['email', 'status', 'updated']]);
  const props = PropertiesService.getScriptProperties();
  if (props.getProperty('FORM_ID')) throw new Error('Already configured. See showLinks.');
  const form = FormApp.create('אוצריא MCP — בקשת קוד אישי');
  form.setDescription('קבלת קוד הפעלה אישי לכתובת החשבון.');
  form.addMultipleChoiceItem().setTitle('בקשת קוד אישי')
    .setChoiceValues(['אני מבקש קוד אישי']).setRequired(true);
  form.setCollectEmail(true);
  form.setAcceptingResponses(false);
  form.setConfirmationMessage('הבקשה התקבלה. בדקו את תיבת הדואר.');
  ScriptApp.newTrigger('onRequest').forForm(form).onFormSubmit().create();
  props.setProperty('FORM_ID', form.getId());
  props.setProperty('SHEET_ID', ss.getId());
  showLinks();
}

function showLinks() {
  const id = PropertiesService.getScriptProperties().getProperty('FORM_ID');
  if (!id) throw new Error('Run setup first.');
  const form = FormApp.openById(id);
  console.log('Respond: ' + form.getPublishedUrl());
  console.log('Edit: ' + form.getEditUrl());
}

function onRequest(e) {
  const email = String(e.response.getRespondentEmail() || '').trim().toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) return;
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    const ss = SpreadsheetApp.openById(PropertiesService.getScriptProperties().getProperty('SHEET_ID'));
    const sh = ss.getSheetByName(TAB);
    const data = sh.getRange(2, 1, sh.getLastRow() - 1, 5).getDisplayValues();
    let i = data.findIndex(r => r[2].toLowerCase() === email);
    if (i >= 0 && data[i][3] === 'sent') return;
    if (i < 0) {
      i = data.findIndex(r => r[1] && !r[2] && !r[3]);
      if (i < 0) {
        if (MailApp.getRemainingDailyQuota() > 0) MailApp.sendEmail(email, 'אוצריא MCP', 'כרגע לא נותרו קודים פנויים.');
        return;
      }
      sh.getRange(i + 2, 3, 1, 3).setValues([[email, 'reserved', new Date()]]);
      SpreadsheetApp.flush();
    }
    if (MailApp.getRemainingDailyQuota() < 1) throw new Error('Mail quota exhausted; resubmit to retry.');
    MailApp.sendEmail(email, 'קוד ההפעלה האישי שלך לאוצריא MCP',
      'שלום,\n\nקוד ההפעלה האישי שלך הוא\n' + data[i][1] +
      '\n\nהזינו אותו במתקין. שמרו את הקוד בסוד ואל תעבירו אותו לאחרים.');
    sh.getRange(i + 2, 4, 1, 2).setValues([['sent', new Date()]]);
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
}
