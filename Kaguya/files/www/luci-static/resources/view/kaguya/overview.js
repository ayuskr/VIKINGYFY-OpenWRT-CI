'use strict';
'require view';
'require rpc';

var statusCall = rpc.declare({ object: 'kaguya_status', method: 'status' });

async function checkPanel(address) {
    if (!address) return null;
    var controller = new AbortController();
    var timeout = setTimeout(function() { controller.abort(); }, 3000);
    try {
        var url = new URL(address);
        if (url.protocol !== 'https:' || url.username || url.password || url.search || url.hash || url.pathname !== '/') return null;
        var options = { credentials: 'omit', redirect: 'error', cache: 'no-store', referrerPolicy: 'no-referrer', signal: controller.signal };
        var responses = await Promise.all([fetch(url.href, options), fetch(new URL('kaguya-web.json', url).href, options)]);
        if (!responses[0].ok || !responses[1].ok || !/text\/html/i.test(responses[0].headers.get('content-type') || '')) return null;
        var marker = await responses[1].json();
        return marker && marker.api_origin === '' ? url.href : null;
    } catch (e) {
        return null;
    } finally {
        clearTimeout(timeout);
    }
}

return view.extend({
    load: async function() {
        var status = await L.resolveDefault(statusCall(), {});
        var link = status.service_state === 'running' ? await checkPanel(status.panel_url) : null;
        return { status: status, link: link };
    },
    render: function(data) {
        var s = data.status;
        var config = typeof s.config_exists === 'boolean' ? (s.config_exists ? '存在' : '不存在') : '未知';
        var service = { running: '运行中', stopped: '未运行' }[s.service_state] || '未知';
        var panel = '待服务启动后检查';
        if (!s.panel_url) panel = '未指定面板地址（/etc/kaguya/panel-url）';
        else if (data.link) panel = E('a', { 'class': 'btn cbi-button', href: data.link, target: '_blank', rel: 'noopener noreferrer' }, '打开面板');
        else if (s.service_state === 'running') panel = '浏览器无法确认面板可访问';
        function row(title, value) {
            return E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, title), E('td', { 'class': 'td' }, value)]);
        }
        return E('div', {}, [E('h2', {}, 'Kaguya'), E('table', { 'class': 'table' }, [
            row('正式配置 /etc/kaguya/config.kaguya', config), row('服务状态（procd）', service), row('Pancake 面板', panel)
        ])]);
    },
    handleSaveApply: null,
    handleSave: null,
    handleReset: null
});
