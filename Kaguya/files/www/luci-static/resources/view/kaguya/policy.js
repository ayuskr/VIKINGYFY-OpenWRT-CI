'use strict';
'require view';
'require rpc';
'require ui';
var read=rpc.declare({object:'kaguya_status',method:'policy_read'});
var init=rpc.declare({object:'kaguya_status',method:'initialize'});
var validate=rpc.declare({object:'kaguya_status',method:'policy_validate',params:['revision','model']});
var apply=rpc.declare({object:'kaguya_status',method:'policy_apply',params:['revision','model']});
var policies={selector:'手动选择',min_moving_avg:'最低移动平均延迟',min:'最低延迟',min_avg10:'最近十次平均延迟',failover:'故障切换',random:'随机'};
var kinds={suffix:'域名后缀',full:'完整域名',keyword:'域名关键词',dip:'目标 IP / CIDR',sip:'来源 IP / CIDR',geosite:'GeoSite',geoip:'GeoIP'};
function button(text,fn){return E('button',{type:'button',class:'btn cbi-button',click:fn},text);}
function input(value,hint,fn,password){var el=E('input',{type:password?'password':'text',placeholder:hint,autocomplete:'off',class:'cbi-input-text'});el.value=value||'';el.oninput=function(){fn(el.value);};return el;}
function select(value,options,fn){var el=E('select',{class:'cbi-input-select'},options.map(function(pair){return E('option',{value:pair[0]},pair[1]);}));el.value=value;el.onchange=function(){fn(el.value);};return el;}
function section(title,headers,rows,add){return E('section',{class:'cbi-section'},[E('h3',{},title),E('div',{style:'overflow-x:auto'},E('table',{class:'table'},[E('tr',{},headers.map(function(h){return E('th',{},h);})),...rows.map(function(cells){return E('tr',{},cells.map(function(c){return E('td',{},c);}));})])),button('添加',add)]);}
return view.extend({
 load:read,
 render:function(data){
    if(data.error)return E('p',{},data.error);
    if(data.unconfigured)return E('div',{},[E('p',{},'尚未初始化 Kaguya。首次启动采用全直连模式。'),button('初始化并启动',ui.createHandlerFn(this,async function(){if(!confirm('初始化配置并启动全直连代理？'))return;var r=await init();if(r.error)throw Error(r.error);location.reload();}))]);
    var box=E('div'),m=data.model,rev=data.revision;
    ['subscriptions','groups','rules'].forEach(function(k){if(!Array.isArray(m[k]))m[k]=[];});
    function named(obj){return Object.entries(obj);}
    function redraw(){
        var targets=[['direct','直连'],['block','阻止'],...m.groups.filter(g=>g.name).map(g=>[g.name,g.name])];
        function remove(list,i){return button('删除',()=>{list.splice(i,1);redraw();});}
        function nameField(row){var el=input(row.name,'英文标识，如 primary',v=>row.name=v);el.onchange=()=>redraw();return el;}
        function outbound(value,fn){var opts=targets.slice();if(!opts.some(p=>p[0]===value))opts.push([value,value+'（引用已失效）']);return select(value,opts,fn);}
        var subs=m.subscriptions.map((s,i)=>[nameField(s),input(s.url,'已有地址留空保留',v=>s.url=v,true),remove(m.subscriptions,i)]);
        var groups=m.groups.map((g,i)=>{
            if(!Array.isArray(g.sources))g.sources=[];
            var names=Array.from(new Set([...m.subscriptions.map(s=>s.name).filter(Boolean),...g.sources]));
            var sources=E('div',{},names.map(n=>{var c=E('input',{type:'checkbox'});c.checked=g.sources.includes(n);c.onchange=()=>{g.sources=g.sources.filter(v=>v!==n);if(c.checked)g.sources.push(n);};return E('label',{},[c,' '+n+' ']);}));
            return [nameField(g),sources,input(g.include,'可选',v=>g.include=v),input(g.exclude,'可选',v=>g.exclude=v),select(g.policy,named(policies),v=>g.policy=v),remove(m.groups,i)];
        });
        var rules=m.rules.map((r,i)=>{function move(j){if(j>=0&&j<m.rules.length){m.rules.splice(j,0,m.rules.splice(i,1)[0]);redraw();}}return [select(r.kind,named(kinds),v=>r.kind=v),input(r.value,'如 example.com',v=>r.value=v),outbound(r.target,v=>r.target=v),E('div',{},[button('上移',()=>move(i-1)),button('下移',()=>move(i+1)),remove(m.rules,i)])];});
        async function submit(save){if(save&&!confirm('保存并应用当前配置？服务运行时将重载。'))return;var controls=box.querySelectorAll('input,button,select');controls.forEach(c=>c.disabled=true);try{var reply=await (save?apply:validate)(rev,JSON.stringify(m));if(reply.error||!reply.ok)throw Error(reply.error||'操作失败');if(save){location.reload();return;}ui.addNotification(null,E('p',{},'配置校验通过。'),'info');}catch(e){ui.addNotification(null,E('p',{},e.message),'danger');}finally{controls.forEach(c=>c.disabled=false);}}
        box.replaceChildren(E('h2',{},'Kaguya 订阅与分流'),section('订阅',['标识','订阅 URL','操作'],subs,()=>{m.subscriptions.push({name:'',url:''});redraw();}),section('代理组',['标识','来源订阅','包含关键词','排除关键词','策略','操作'],groups,()=>{m.groups.push({name:'',sources:[],include:'',exclude:'',policy:'selector'});redraw();}),section('分流规则（从上到下匹配）',['匹配类型','匹配值','出站','操作'],rules,()=>{m.rules.push({kind:'suffix',value:'',target:'direct'});redraw();}),E('label',{},['兜底出站 ',outbound(m.fallback,v=>m.fallback=v)]),E('p',{},[button('仅校验',()=>submit(false)),button('保存并应用',()=>submit(true))]));
    }
    redraw();return box;
 },handleSaveApply:null,handleSave:null,handleReset:null
});
