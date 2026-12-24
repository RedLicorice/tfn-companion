/// Answers of a real board (Waveshare AMOLED 1.75C), with made-up names and ids.
library;

const boardId = '0123456789abcdef';
const pool = '{"state":"none","pool":"","name":"","members":0,"list":[],"id":"$boardId","mac":"020000000001"}';
const boards =
    '{"me":{"name":"TFN TEST","ip":"192.0.2.10","app":"MENU","screen":"on","books":false,"cam":false,'
    '"board":"Waveshare ESP32-S3 Touch AMOLED 1.75C","ver":"DEV-1","fw":"x","kind":"am175","bat":73,"chg":false,'
    '"mv":3849,"linked":false},"lan":[{"name":"KITCHEN","ip":"192.0.2.11","app":"CLOCK"}]}';
const ctl =
    '{"app":"MENU","screen":"off","fps":46.8,"frame_max":49,"frames_slow":0,"bright":60,"vol":105,"mute":false,'
    '"apps":["MENU","STORE","CAMERA REMOTE"],"menu":[["STORE",1],["CAMERA REMOTE",1]]}';
const notifyApps =
    '{"ok":true,"apps":[{"id":"com.apple.MobileSMS","name":"\u200eMessages","n":12,"last":1797890000,"f":"on"},'
    '{"id":"com.example.chat","name":"Chat","n":3,"last":0,"f":"list"}],"dnd":{"on":true,"from":1320,"to":420}}';
const apps =
    '{"kind":"am175","abi":1,"rev":42,"policy":0,"dev":true,"safe":false,"board":{"total":25817088,"free":23416832},'
    '"card":{"in":true,"total":1000000,"free":250000},"crash":"","max":256,"apps":[{"id":"weather","name":"WEATHER",'
    '"ver":"1.0.0","code":1,"group":"UTIL","place":"board","state":"dev","bytes":351220,"ram":406104,"loaded":false,'
    '"req":false,"rev":37,"perms":16,"form":true,"watch":0},{"id":"clock","name":"CLOCK","ver":"1.0.0","code":2,'
    '"group":"UTIL","place":"card","state":"bad_sig","bytes":141932,"ram":143688,"loaded":false,"req":true,"rev":33,'
    '"perms":0,"form":false,"watch":0}],"fw":"DEV-1","builtin":["SETUP"]}';
const midiRows =
    "<h2 id=midi>MIDI songs for TILES</h2><div class=f><input type=file id=mf><button class=m>UPLOAD</button></div>"
    "<div class=f><span class=n>polka.mid<br><span class=s>3 channels, 1:20</span></span>"
    "<a class=b href='/f/midi/polka.mid' download>DOWNLOAD</a>"
    "<a class='b d' href='#' onclick=\"del('/del/midi/polka.mid')\">DELETE</a></div>"
    "<div class=f><span class=n>bad.mid<br><span class=s style='color:#ff8080'>no notes</span></span>"
    "<a class=b href='/f/midi/bad.mid' download>DOWNLOAD</a></div>"
    "<div class=f><span class=n>tune.wav</span><a class=b href='/f/exports/tune.wav' download>WAV</a></div>";
const accountPage =
    "<html><body><nav><a href='/files'>Files</a></nav><h2>WEATHER: the account</h2>"
    "<p class=i>The app says: waiting for a key</p>"
    "<p class=i>Get a key at <a style='color:#7fb2ff' target=_blank href='https://weather.example/keys'>"
    "https://weather.example/keys</a> &amp; type it</p><form method=post action='weather'>"
    "<div class=f><span class=n>City</span><input name='city' type=text autocomplete=off placeholder='' "
    "value='L&#39;Aquila'></div>"
    "<div class=f><span class=n>Key</span><input name='key' type=password placeholder='SET: type to change' value=''></div>"
    "<div class=f><span class=n>Units</span><select name='units'><option>C</option><option selected>F</option></select></div>"
    "<div class=f><button class=m>SAVE</button><button name=op value=logout>LOG OUT</button></div></form>"
    "<div class=f><span class=n>The login</span><a class=b target=_blank href='https://weather.example/auth?a=1&amp;b=2'>"
    "LOG IN</a></div></body></html>";
const pad =
    '{"name":"G-OS PAD","active":1,"profiles":[{"name":"RETRO","mode":0,"dirs":8,"dead":6,"range":25,"auto":0,"fire":1,'
    '"usey":1,"invx":0,"invy":0,"touch":0,"bl":1,"br":2,"gu":0,"gd":0,"gl":0,"gr":0,"gk":0,"gs":0,"gn":0,"hg":20,'
    '"click":1,"mstyle":0,"msens":5},{"name":"MOTION","mode":2,"dirs":8,"dead":4,"range":30,"auto":0,"fire":1,"usey":1,'
    '"invx":0,"invy":0,"touch":0,"bl":1,"br":2,"gu":3,"gd":4,"gl":5,"gr":6,"gk":7,"gs":8,"gn":9,"hg":20,"click":0,'
    '"mstyle":0,"msens":5}]}';

const nav =
    "<html><body><header><h1>Arcade</h1></header><nav><a href='/files'>Files</a><a href='/'>Songs</a>"
    "<a href='/#midi'>MIDI songs</a><a href='/walkie'>Walkie &amp; friends</a><a href='/apps'>Apps</a>"
    "<a href='/companions'>Companions</a><a href='/pad'>Gamepad</a></nav><a href='/not-a-section'>x</a></body></html>";
