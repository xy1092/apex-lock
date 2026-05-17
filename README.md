# Apex Region Lock

Windows 终端版 Apex 锁区脚本。它用 Windows 防火墙创建出站阻断规则：你选择要保留的地区，脚本会下载 AWS 官方最新 IP 段，把其它常见 Apex 数据中心所在 AWS 区域封掉。

> 说明：这不是加速器，只是减少匹配到远区/鬼服的概率。它不能优化你到东京、香港、新加坡本身的线路。

## 使用

1. 把 `ApexRegionLock.ps1` 放到 Windows 电脑上。
2. 右键开始菜单，打开“终端(管理员)”或“PowerShell(管理员)”。
3. 进入脚本目录后运行：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\ApexRegionLock.ps1
```

脚本会显示地区菜单。输入要保留的地区编号即可，例如：

```text
1,2,3
```

这表示保留东京、香港、新加坡，屏蔽菜单中其它地区。

## 常用命令

查看可选地区：

```powershell
.\ApexRegionLock.ps1 -Mode list
```

直接保留东京、香港、新加坡：

```powershell
.\ApexRegionLock.ps1 -KeepRegions ap-northeast-1,ap-east-1,ap-southeast-1
```

查看已安装规则：

```powershell
.\ApexRegionLock.ps1 -Mode status
```

解除锁区：

```powershell
.\ApexRegionLock.ps1 -Mode remove
```

如果脚本没有自动找到 Apex，可以手动指定：

```powershell
.\ApexRegionLock.ps1 -ApexPath "D:\SteamLibrary\steamapps\common\Apex Legends\r5apex.exe"
```

## 注意

- 脚本默认只屏蔽 AWS `EC2` IPv4 段，并且优先把规则限定到 `r5apex.exe`。
- 如果 Apex 服务器迁移到非 AWS，或者某个数据中心使用了未列出的云区，这个方式会漏封。
- 不建议勾上太多要保留的地区；保留东京/香港/新加坡通常更符合国内玩家需求。
- 如果进不去游戏或匹配异常，先运行 `.\ApexRegionLock.ps1 -Mode remove` 回滚。
