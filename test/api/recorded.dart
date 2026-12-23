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
const nav =
    "<html><body><header><h1>Arcade</h1></header><nav><a href='/files'>Files</a><a href='/'>Songs</a>"
    "<a href='/#midi'>MIDI songs</a><a href='/walkie'>Walkie &amp; friends</a><a href='/apps'>Apps</a>"
    "<a href='/companions'>Companions</a><a href='/pad'>Gamepad</a></nav><a href='/not-a-section'>x</a></body></html>";
