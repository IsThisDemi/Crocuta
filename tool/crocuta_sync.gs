/**
 * Crocuta — sync between devices.
 *
 * Paste it into https://script.google.com as a new project, then
 * Deploy → New deployment → Web app, with:
 *   Execute as:        Me
 *   Who has access:    Anyone
 *
 * Then in Crocuta: Settings -> Sync -> Set Up Sync, and paste the
 * deployment URL (it ends with /exec). On the other devices paste the
 * code from "Copy Setup Code" instead.
 *
 * "Anyone" is necessary because the app doesn't sign in with Google: the
 * protection is a secret. You don't need to pick it: the app generates it,
 * and the script adopts the first one it receives and from then on accepts
 * only that one. It's not real authentication — whoever had the URL and
 * the secret could read the library — so nothing should go here that you
 * would mind having read. For favorites and plays it's fine.
 *
 * To start over with a new secret: Project settings -> Script
 * properties, delete "secret".
 *
 * The data lives in a JSON file inside YOUR Drive, not in this script.
 */

// Empty: the first secret received is adopted. If you prefer to fix it
// by hand, write it here and use the same one in the setup code.
const SECRET = '';

// The file is created on the first save. The name is the one from when
// the app was called Yeen Music, and it stays: changing it would mean
// not finding the data already synced on the user's Drive.
const FILE_NAME = 'yeen-music-sync.json';

function doGet(e) {
  if (!_allowed(e.parameter.secret)) return _deny();
  return _json(_read());
}

function doPost(e) {
  var body;
  try {
    body = JSON.parse(e.postData.contents);
  } catch (err) {
    return _json({ error: 'unreadable body' });
  }
  if (!_allowed(body.secret)) return _deny();
  if (body.action !== 'put') return _json({ error: 'unknown action' });

  // The lock keeps two devices saving at the same instant from
  // overwriting each other mid-file.
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    _write(body.data || {});
    return _json({ ok: true });
  } finally {
    lock.releaseLock();
  }
}

// The secret fixed above or, if empty, the one adopted at the first
// request. A short one isn't adopted: it would be easy to guess.

function _allowed(given) {
  given = given || '';
  if (SECRET) return given === SECRET;
  var props = PropertiesService.getScriptProperties();
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    var mine = props.getProperty('secret');
    if (!mine) {
      if (given.length < 32) return false;
      props.setProperty('secret', given);
      return true;
    }
    return given === mine;
  } finally {
    lock.releaseLock();
  }
}

function _read() {
  var files = DriveApp.getFilesByName(FILE_NAME);
  if (!files.hasNext()) return {};
  try {
    return JSON.parse(files.next().getBlob().getDataAsString());
  } catch (err) {
    return {};
  }
}

function _write(data) {
  var text = JSON.stringify(data);
  var files = DriveApp.getFilesByName(FILE_NAME);
  if (files.hasNext()) {
    files.next().setContent(text);
  } else {
    DriveApp.createFile(FILE_NAME, text, MimeType.PLAIN_TEXT);
  }
}

function _json(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(
    ContentService.MimeType.JSON
  );
}

function _deny() {
  return _json({ error: 'invalid secret' });
}
