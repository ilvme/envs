# 登录时：拉起 WSL + envs 容器，刷新 portproxy 到当前 WSL 虚拟 IP，并补齐防火墙入站规则。
# 由计划任务 "WSL envs autostart" 以管理员身份调用（RunLevel Highest，无 UAC 弹窗）。
# NAT 模式下 WSL 虚拟 IP 每次重启可能变化，portproxy 必须跟着刷新；
# 防火墙规则不随重启失效，但新增端口时靠这里统一补齐，免得手工漏。
$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'   # wsl.exe 默认输出 UTF-16LE，PowerShell 解析时字符间会夹 NUL 字节

$distro   = 'Ubuntu'
$repoWin  = 'C:\Users\kangjia\Documents\code\envs'
$repoWsl  = '/mnt/c/Users/kangjia/Documents/code/envs'
$services = 'mysql redis gitlab nexus'
$hostIp   = $null                 # 宿主 LAN IP：仓库是公开的，内网地址不入库，从 gitignored 的 .env 读
$envFile  = Join-Path $repoWin '.env'
$ipMatch  = Select-String -Path $envFile -Pattern '^\s*LAN_IP\s*=\s*(\S+)' | Select-Object -First 1
if (-not $ipMatch) { throw "$envFile 里没有 LAN_IP，portproxy 不知道要监听哪个宿主地址" }
$hostIp   = $ipMatch.Matches[0].Groups[1].Value
$lanPorts = @(8929, 8928, 2224, 8081, 33060, 6379)     # LAN 侧暴露端口，与 compose 发布端口一致（8928 = GitLab Pages，8081 = Nexus）
# 沿用手工建规则时的命名，脚本只补缺失的，不重复建
$fwNames  = @{ 8929 = 'envs GitLab 8929'; 8928 = 'envs GitLab Pages 8928'; 2224 = 'envs GitLab 2224'; 8081 = 'envs Nexus 8081';
               33060 = 'envs MySQL 33060'; 6379 = 'envs Redis 6379' }

$logPath = Join-Path $repoWin 'scripts\autostart.log'

function Write-Log([string]$Line) {
    Add-Content -Path $logPath -Value ("{0} {1}" -f (Get-Date -Format s), $Line) -Encoding UTF8
}

# 必须是简单函数（$args 原样透传）。写成 [Parameter(ValueFromRemainingArguments)]
# 的 advanced 函数时，传给 wsl 的 "-o" 会被当成 -OutVariable/-OutBuffer 缩写，
# 抛 AmbiguousParameter，wsl 根本没被调用（表现为输出空、$LASTEXITCODE 还是旧值）。
# 函数内局部放宽 EAP：wsl.exe 每次都往 stderr 打一行 NAT localhost 代理告警，
# 在 Stop 下哪怕 2>$null 也会被提升成终止错误。
function Invoke-Wsl {
    $ErrorActionPreference = 'Continue'
    & wsl.exe -d $distro -u root -- @args
}

try {
    # 1) 启动发行版（systemd 随之启动 docker.service）
    Invoke-Wsl true | Out-Null

    # 2) 等 dockerd 就绪
    for ($i = 0; $i -lt 90; $i++) {
        Invoke-Wsl docker info 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { break }
        Start-Sleep -Seconds 1
    }

    # 3) 补齐容器（mysql/redis 是 restart:no，不会随 dockerd 自启）
    Invoke-Wsl bash -lc "cd $repoWsl && docker compose up -d $services" | Out-Null

    # 4) 读取 WSL 当前虚拟 IP（NAT 段 eth0）
    $ipRaw = (Invoke-Wsl ip -4 -o addr show eth0 2>&1 | Out-String) -replace "`0", ''
    if ($ipRaw -notmatch 'inet (\d+\.\d+\.\d+\.\d+)') { throw "无法获取 WSL 虚拟 IP，原始输出: $ipRaw" }
    $wslIp = $Matches[1]

    # 5) 刷新 portproxy：宿主 LAN IP -> WSL 虚拟 IP
    foreach ($port in $lanPorts) {
        netsh interface portproxy delete v4tov4 listenaddress=$hostIp listenport=$port 2>$null | Out-Null
        netsh interface portproxy add    v4tov4 listenaddress=$hostIp listenport=$port connectaddress=$wslIp connectport=$port | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "portproxy add $port 失败（脚本必须以管理员身份运行）" }
    }

    # 6) 补齐防火墙入站规则：portproxy 监听在宿主 LAN IP 上，入站流量照样过防火墙
    foreach ($port in $lanPorts) {
        $name = $fwNames[$port]
        $rule = Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue
        if (-not $rule) {
            New-NetFirewallRule -DisplayName $name -Direction Inbound -Action Allow `
                -Protocol TCP -LocalPort $port -Profile Any | Out-Null
            Write-Log "firewall add $name"
        }
        elseif ($rule.Enabled -ne 'True') {
            Set-NetFirewallRule -DisplayName $name -Enabled True | Out-Null
            Write-Log "firewall enable $name"
        }
    }

    Write-Log "ok wslIp=$wslIp"
}
catch {
    Write-Log ("ERROR " + $_.Exception.Message)
    throw
}
