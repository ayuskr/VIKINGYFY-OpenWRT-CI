'use strict';
'require view';
'require rpc';
var getStatus = rpc.declare({ object: 'kaguya_status', method: 'status' });
function address(raw) {
    try { var u = new URL(raw); return u.protocol === 'https:' && !u.username && !u.password && !u.search && !u.hash && u.pathname === '/' ? u.href : null; } catch (_) { return null; }
}
async function reachable(url) {
    if (!url) return false;
    var controller = new AbortController();
    var timeout = setTimeout(function() { controller.abort(); }, 3000);
    try {
        var opts = {credentials:'omit', redirect:'error', cache:'no-store', referrerPolicy:'no-referrer', signal:controller.signal};
        var res = await Promise.all([fetch(url, opts), fetch(new URL('kaguya-web.json', url), opts)]);
        return res[0].ok && /text\/html/i.test(res[0].headers.get('content-type') || '') && res[1].ok && (await res[1].json()).api_origin === '';
    } catch (_) { return false; } finally { clearTimeout(timeout); }
}
return view.extend({
    load: async function() {
        var s = await L.resolveDefault(getStatus(), {});
        var url = address(s.panel_url);
        return {s:s, url:url, ok:s.service_state === 'running' && await reachable(url)};
    },
    render: function(d) {
        function row(k,v) { return E('tr',{ 'class':'tr' },[E('td',{ 'class':'td' },k),E('td',{ 'class':'td' },v)]); }
        var s=d.s, panel=!d.url ? '未指定面板地址' : s.service_state !== 'running' ? '等待服务启动' : '浏览器未能验证面板。可在局域网内复制下方 HTTPS 地址直接打开。';
        if (d.ok) panel=E('a',{href:d.url,target:'_blank',rel:'noopener noreferrer','class':'btn cbi-button'},'打开面板');
        var rows=[row('正式配置',s.config_exists === true ? '存在' : s.config_exists === false ? '不存在' : '未知'),row('服务状态',({running:'运行中',stopped:'未运行'})[s.service_state] || '未知'),row('Pancake 面板',panel)];
        if(d.url) rows.push(row('面板地址',E('code',{},d.url)));
        rows.push(row('配置管理', E('a', {href:L.url('admin','services','kaguya','policy'),'class':'btn cbi-button'}, s.config_exists === false ? '首次设置' : '订阅与分流')));
        return E('div',{},[E('h2',{},'Kaguya'),E('table',{'class':'table'},rows)]);
    },handleSaveApply:null,handleSave:null,handleReset:null
});
