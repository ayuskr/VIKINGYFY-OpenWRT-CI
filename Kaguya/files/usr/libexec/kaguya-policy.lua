local json = require 'luci.jsonc'
local dir = '/etc/kaguya/'
local config = dir .. 'config.kaguya'
local candidate = dir .. '.luci-candidate.kaguya'
local backup = dir .. '.luci-previous'
local marker = '# Kaguya LuCI policy v1\n'
local function need(ok, message) if not ok then error(message, 0) end end
local function read(path)
    local f = io.open(path, 'rb'); if not f then return nil end
    local s = f:read('*a'); f:close(); return s
end
local function write(path, s)
    local f = assert(io.open(path, 'wb')); assert(f:write(s)); assert(f:close())
end
local function output(cmd)
    local f = assert(io.popen(cmd)); local s = f:read('*a'); f:close(); return s
end
local function revision() return assert(output('sha256sum /etc/kaguya/config.kaguya'):match('^%x+')) end
local function rows(t)
    need(type(t)=='table','缺少表单列表'); local n=0
    for k in pairs(t) do need(type(k)=='number' and k>=1 and k<=#t and k==math.floor(k),'列表格式无效'); n=n+1 end
    need(n==#t and n<=512,'列表过长或格式无效'); return t
end
local function id(s) return type(s)=='string' and #s<=64 and s:match('^[A-Za-z_][A-Za-z0-9_]*$') end
local function quoted(s)
    need(type(s)=='string' and #s<=8192 and not s:find("[%c'\\]"),'字段含有不支持的引号、反斜杠或控制字符'); return "'"..s.."'"
end
local function generate(m, previous)
    local out, subs, groups, old = {}, {}, {direct=true,block=true}, {}
    for _,s in ipairs(previous.subscriptions or {}) do old[s.name]=s.url end
    local function line(s) out[#out+1]=s end
    if #rows(m.subscriptions)>0 then
        line('subscription {')
        for _,s in ipairs(m.subscriptions) do
            need(id(s.name) and not subs[s.name],'订阅标识无效或重复'); subs[s.name]=true
            if s.url=='' then s.url=old[s.name] end
            need(type(s.url)=='string' and s.url:match('^https?://[^/%s]+') and not s.url:find('%s'),'订阅需要有效的 HTTP(S) 地址；更名时请重新输入 URL')
            line('  '..s.name..': '..quoted(s.url))
        end
        line('}')
    end
    local policies={selector=true,min_moving_avg=true,min=true,min_avg10=true,random=true,failover=true}
    if #rows(m.groups)>0 then
        line('group {')
        for _,g in ipairs(m.groups) do
            need(id(g.name) and not groups[g.name],'代理组标识无效、重复或使用了保留名称'); groups[g.name]=true
            need(policies[g.policy], '未知选路策略'); local sources={}
            for _,name in ipairs(rows(g.sources)) do need(subs[name], '组 '..g.name..' 引用了不存在的订阅'); sources[#sources+1]=name end
            need(#sources>0,'组 '..g.name..' 至少需要一个订阅')
            local filter='subtag('..table.concat(sources, ', ')..')'
            for _,k in ipairs({'include','exclude'}) do
                if g[k] and g[k]~='' then filter=filter..(k=='exclude' and ' && !' or ' && ')..'name(keyword: '..quoted(g[k])..')' end
            end
            line('  '..g.name..' {'); line('    filter: '..filter); line('    policy: '..g.policy); line('  }')
        end
        line('}')
    end
    line('routing {')
    for i,r in ipairs(rows(m.rules)) do
        need(groups[r.target],'规则 '..i..' 引用了不存在的出站'); local value=quoted(r.value)
        need(#r.value>0,'规则 '..i..' 的匹配值为空')
        local expr=({suffix='domain(suffix: '..value..')',full='domain(full: '..value..')',keyword='domain(keyword: '..value..')',dip='dip('..value..')',sip='sip('..value..')',geosite='domain(geosite: '..value..')',geoip='dip(geoip: '..value..')'})[r.kind]
        need(expr,'未知匹配类型'); line('  '..expr..' -> '..r.target)
    end
    need(groups[m.fallback],'兜底出站不存在'); line('  fallback: '..m.fallback); line('}')
    return table.concat(out,'\n')..'\n'
end
local function run()
    local op=arg[1]
    if op=='initialize' then
        need(not read(config),'配置已存在，请刷新'); need(os.execute("printf 'START\\n' | sh /usr/bin/kaguya-setup >/dev/null 2>&1")==0,'初始化或启动失败，请查看系统日志和概览'); return {ok=true}
    end
    local text=read(config); if not text then return {unconfigured=true} end
    local previous={subscriptions={},groups={},rules={},fallback='direct'}
    local start=text:find(marker,1,true); local prefix
    if start then
        prefix=text:sub(1,start-1)
        local encoded, body=text:sub(start+#marker):match('^# model ([^\n]+)\n(.*)$')
        previous=encoded and json.parse(encoded); need(previous and body==generate(previous,previous),'表单管理段已被手动修改，未覆盖')
    else
        prefix=text:match('^(.-)routing%s*{%s*fallback:%s*direct%s*}%s*$')
        need(prefix and not ('\n'..prefix):match('\n%s*routing%s*{') and not ('\n'..prefix):match('\n%s*subscription%s*{') and not ('\n'..prefix):match('\n%s*group%s*{') and not ('\n'..prefix):match('\n%s*include%s*{'),'已检测到自定义配置，表单不会自动覆盖。支持首次设置生成的全直连配置。')
    end
    local rev=revision()
    if op=='policy_read' then
        for _,s in ipairs(previous.subscriptions) do s.url='' end
        return {model=previous,revision=rev}
    end
    local req=json.parse(io.read('*a')); need(req and req.revision==rev,'配置已变化，请刷新后再编辑')
    local model=json.parse(req.model or ''); need(type(model)=='table','表单格式错误')
    local body=generate(model,previous)
    write(candidate,prefix..marker..'# model '..json.stringify(model)..'\n'..body)
    need(os.execute('/usr/bin/kaguya validate -c /etc/kaguya/.luci-candidate.kaguya >/dev/null 2>&1')==0,'Kaguya 配置校验失败，请核对规则值、组名和订阅')
    if op=='policy_validate' then return {ok=true} end
    need(revision()==rev,'配置已变化，请刷新')
    local services=json.parse(output("ubus -t 3 call service list '{\"name\":\"kaguya\"}'")); need(services,'无法确认服务状态')
    local running=false
    for _,instance in pairs(((services.kaguya or {}).instances or {})) do if instance.running then running=true end end
    write(backup,text); assert(os.rename(candidate,config))
    if running and os.execute('/usr/bin/kaguya reload >/dev/null 2>&1')~=0 then
        assert(os.rename(backup,config)); os.execute('/usr/bin/kaguya reload >/dev/null 2>&1'); error('重载失败，已恢复原配置；请查看服务日志',0)
    end
    return {ok=true,running=running}
end
local ok,result=pcall(run)
os.remove(candidate)
print(json.stringify(ok and result or {error=tostring(result)}))
