import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import test from 'node:test';
const sandbox=vm.createContext({});
vm.runInContext(readFileSync(new URL('../../assets/cooking.js',import.meta.url),'utf8'),sandbox);
const modules=['chat-source','chat-slash-format','chat-html-inline','chat-transcript','discourse-local-dates','spoiler-alert','offline-missing-uploads'].map(id=>({id}));
function cook(raw,context={},snapshot={},profile='chat') {
 const result=JSON.parse(sandbox.cook(JSON.stringify({raw,profile,configuration:{modules},snapshot:{baseUrl:'https://a.test',context,pluginContext:{'discourse-local-dates':{settings:{discourse_local_dates_enabled:true}}},...snapshot}})));
 assert.equal(result.failure,undefined,JSON.stringify(result));return result.html;
}
test('Chat slash recognition and single-paragraph formatting',()=>{
 assert.equal(cook('/me **waves**',{authorUsername:'<Alice>'}),'<p><em class="chat-message-action">&lt;Alice&gt; <strong>waves</strong></em></p>');
 assert.equal(cook('/shrug'),'<p>¯\\_(ツ)_/¯</p>');
 assert.equal(cook('/tableflip wow'),'<p>wow (╯°□°)╯︵ ┻━┻</p>');
 assert.match(cook('/ME waves',{authorUsername:'A'}),/\/ME waves/);
 assert.match(cook('/me waves\n',{authorUsername:'A'}),/\/me waves/);
 assert.match(cook('/me - item',{authorUsername:'A'}),/^<ul>/);
 assert.doesNotMatch(cook('/me - item',{authorUsername:'A'}),/chat-message-action/);
});
test('ordinary and bot dialects',()=>{
 assert.equal(cook('# Heading'),'<p># Heading</p>');
 assert.match(cook('# Heading',{authorId:-1}),/<h1>/);
 assert.match(cook('<kbd onclick="bad()">K</kbd> <mark>M</mark>'),/<kbd>K<\/kbd> <mark>M<\/mark>/);
 assert.doesNotMatch(cook('[details=Title]Secret[/details]'),/<details/);
});
test('rich-editor table cells keep explicit line breaks', () => {
 const table = '| Title |\n| --- |\n| First<br>Second |';
 assert.match(cook(table), /<td>First<br>Second<\/td>/);
});
test('transcript nested chat dialect',()=>{
 const html=cook('[chat quote="Alice;1;2026-01-01T12:00:00Z" channel="General" channelId="2"]\n# Heading\n[/chat]',{}, {},'post');
 assert.match(html,/class="chat-transcript"/);assert.match(html,/<p># Heading<\/p>/);assert.match(html,/data-message-id="1"/);
});
test('local dates normalize and use UTC with fixed locale',()=>{
 const html=cook('[date=2026-3-29 time=02:30:00 timezone="Europe/Paris"]');
 assert.match(html,/data-date="2026-03-29"/);assert.match(html,/2026-03-29T01:30:00Z/);
 const french=cook('[date=2026-3-29 format="LL"]',{locale:'fr'});
 assert.match(french,/29 mars 2026/);
 assert.match(cook('[date=2026-3-29 format="LL"]'),/March 29, 2026/);
});
test('nested transcript hashtag priority differs from its post parent',()=>{
 const tag={type:'tag',slug:'same',ref:'same',id:1,text:'Tag',relative_url:'/tag/same'};
 const channel={type:'channel',slug:'same',ref:'same',id:2,text:'Channel',relative_url:'/chat/c/-/2'};
 const html=cook('#same\n\n[chat quote="Alice;1;2026-01-01" channelId="2"]\n#same\n[/chat]',{}, {hashtags:{'same::tag':tag,'same::channel':channel}},'post');
 assert.match(html,/href="\/tag\/same"/);assert.match(html,/href="\/chat\/c\/-\/2"/);
});
test('transcript metadata is text and cannot inject HTML',()=>{
 const html=cook('[chat quote="Alice;1;2026-01-01" channel="<img src=x onerror=bad()>" channelId="javascript:bad()" threadTitle="<script>bad()</script>"]\nhello\n[/chat]');
 assert.doesNotMatch(html,/<img|<script|href="javascript/);assert.match(html,/&lt;img/);
});

for (const profile of ['post','chat']) test(`nested Chat selects ${profile}-only syntax and token modules`,()=>{
 const raw='==TOKEN==\n\n[chat quote="Alice;1;2026-01-01" channelId="2"]\n==TOKEN==\n[/chat]';
 const result=JSON.parse(sandbox.cook(JSON.stringify({raw,profile:'post',configuration:{modules:[
  {id:'chat-transcript'}, {id:'fixture-mark',profiles:[profile]},
  {id:'fixture-tokens',profiles:[profile],dependencies:['fixture-mark']},
 ]},snapshot:{pluginContext:{'cooking-fixture':{replace:'REPLACED'}}}})));
 assert.equal(result.failure,undefined);
 const [outer,inner]=result.html.split('<div class="chat-transcript"');
 assert.match(profile==='post'?outer:inner,/<mark data-fixture="bundled">REPLACED<\/mark>/);
 assert.match(profile==='post'?inner:outer,/==TOKEN==/);
 assert.doesNotMatch(profile==='post'?inner:outer,/<mark/);
});

for (const mode of ['missing-dependency','disabled-owner']) test(`nested Chat excludes ${mode}`,()=>{
 const result=JSON.parse(sandbox.cook(JSON.stringify({
  raw:'[chat quote="Alice;1;2026-01-01" channelId="2"]\n==TOKEN==\n[/chat]',profile:'post',
  configuration:{modules:[{id:'chat-transcript'},
   {id:'fixture-mark',profiles:[mode==='missing-dependency'?'post':'chat'],...(mode==='disabled-owner'?{enabledSetting:'fixture_enabled'}:{})},
   {id:'fixture-tokens',profiles:['chat'],dependencies:['fixture-mark']}]},
  snapshot:{pluginContext:{'cooking-fixture':{replace:'REPLACED',settings:{fixture_enabled:false}}}},
 })));
 assert.equal(result.failure,undefined);
 assert.match(result.html,/==TOKEN==/);
 assert.doesNotMatch(result.html,/<mark|REPLACED/);
});
