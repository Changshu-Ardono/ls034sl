# ls034sl

适用于 **LifeSmart（云起）超级碗闪联版（`LS034SL`）** 的开源 Lua 固件与**纯局域网免拆 OTA 刷机工具链**，保留原装 **ESP8266EX + STM8S105** 双 MCU 架构与原厂 NodeMCU 底层驱动，将其改造为完全本地化、免云端的 360° 万能红外遥控器与 19 颗 5050 RGB 氛围灯，支持原生接入 **Home Assistant** 与后续无线 HTTP OTA。

```text
9× 红外发射 + 1× 红外接收 + 19× RGB 5050 灯珠 + 实体按键
                    │
               STM8S105 (原厂协处理器)
                    │ 板内串口 UART0 115200 8N1 (TL1 协议)
               ESP8266EX (原厂 NodeMCU + 开源 Lua 固件)
                    ├── HTTP :80 ──► /light, /ir/learn, /ir/send
                    ├── HTTP :80 ──► /ota/upload, /ota/reboot, /status, /eval
                    └── 实体按键 (GPIO5) ──► 本地短按开关 RGB 灯
```

## 主要特性

- **纯局域网免拆首刷（无需拆机、无需焊接、无需劫持云端）**
  - 利用原厂 NodeMCU 开放的局域网 `TCP:12346` 本地服务与 `upgrade.lua` + `file.list` 加盐 MD5 校验机制，一条命令即可将开源 Lua 固件无线写入设备。
- **防变砖双保险设计**
  - 保留原厂 `init.lua` 的 10 次异常自动回退原厂备份（`f_*`）机制；
  - `main.lua` 启动后先重置崩溃计数、连接 Wi-Fi（超时自动开启无密码兜底热点 `LS034SL-Rescue`）并拉起端口 `80` 救援/OTA 服务，延时 3 秒再以 `pcall` 安全加载业务脚本 `app.lua`。
- **完整硬件能力**
  - **RGB 氛围灯**：通过 `mep.mep_tl1set(1, 0xff, 0x00RRGGBB, 0x04)` 控制 19 颗 5050 灯珠，支持开关、`#RRGGBB` 及 `r/g/b` 调色；
  - **通用红外学习与发射**：支持 `POST /ir/learn` 捕获 STM8 上报的原始红外脉冲帧（`GET /state` 读取 `last_ir_hex`），再通过 `POST /ir/send` 发射任意协议的 STM8 红外十六进制帧；
  - **实体按键**：`GPIO5`（NodeMCU 1 号脚）短按直接开关氛围灯并记忆上次颜色。

## 硬件信息

| 功能         | 芯片 / 引脚                   | 说明                                                                                          |
| ------------ | ----------------------------- | --------------------------------------------------------------------------------------------- |
| Wi-Fi MCU    | ESP8266EX                     | 26MHz 晶振，1MB SPI Flash（W25Q80）；原厂运行 NodeMCU + SPIFFS（`0x081000`–`0x0affff`）       |
| 协处理器 MCU | STM8S105                      | 16MHz，负责 9 颗红外发射管、1 颗红外接收管与 19 颗 RGB LED 驱动                               |
| 板内串口     | ESP8266 `UART0` ↔ STM8 `UART` | `115200 8N1`，TL1 二进制帧（`10 02 <len> <payload> <crc8>`）；需先调用 `mep.set_lsrm(3)` 开启 |
| 实体按键     | `GPIO5`（NodeMCU pin 1）      | 低电平触发，短按切换氛围灯开关                                                                |

## 快速开始（免拆首刷）

> AI in, AI out；本文档由 AI 编写，因此建议使用 AI 执行刷写工作。

### 1. 让原厂超级碗接入局域网

未配网的原厂 LS034SL 上电后会自动连接以下默认 2.4G Wi-Fi：

- **SSID**：`LifeSmart_AP`
- **密码**：`12345678`（WPA2-PSK）

在你的路由器（或手机/电脑）上临时创建一个同名 2.4G 热点，给超级碗通电，几秒后在路由器的 DHCP 租约列表中找到 `NODE-XXXXXX` 对应的局域网 IP（例如 `192.168.2.218`）。

### 2. 执行首次免拆 LAN OTA

```bash
nix develop
make stock-ota DEVICE_IP=<设备IP> LOCAL_IP=<本机局域网IP>
```

脚本会在本机起一个临时 HTTP 服务，连接 `<设备IP>:12346` 下发升级指令；设备会自动拉取 `file.list`、`main.lua` 与 `app.lua`，校验 MD5 后重启两次并上线。

### 3. 配置正式 Wi-Fi、启用 Token 鉴权并撤销临时热点

```bash
# 写入正式 Wi-Fi
curl -X POST "http://<设备IP>/ota/upload?file=wifi.conf" \
  -d '{SSID="你的WiFi名称",Key="你的WiFi密码"}'

# 可选：启用局域网访问 Token 鉴权（启用后 /light、/ir/*、/ota/*、/eval 均需携带 X-Token 或 Authorization: Bearer）
curl -X POST "http://<设备IP>/ota/upload?file=auth.conf" \
  -d '{TOKEN="你的随机Token"}'

curl -X POST "http://<设备IP>/ota/reboot"
```

设备重启连上你的正式 Wi-Fi 后，即可删除路由器上的临时 `LifeSmart_AP` 热点。

> **防锁死逃生窗口**：即使启用了 `auth.conf` 且忘记 Token，以下任一方式均可免鉴权开放 `/ota/*` 进行重置或重刷：
>
> 1. **开机前 30 秒**：重新插拔电源后 30 秒内自动开放 `/ota/*`；
> 2. **长按实体按键 5 秒**：运行中长按按键约 5 秒（亮蓝灯提示），开放 60 秒 `/ota/*` 救援窗口。

### 4. 后续无线更新

```bash
# 未启用鉴权
make ota DEVICE_IP=<设备IP>

# 已启用鉴权（或处于逃生窗口内可不传 --token）
python3 tools/ota.py <设备IP> lua/main.lua lua/app.lua --token <你的Token> --reboot
```

`tools/ota.py` 会自动同步更新 `u_*` 与 `file.list` 校验文件，确保每次重启都通过原厂 `init.lua` 校验。

## HTTP API（端口 80）

| 接口                      |  方法  | 说明                                                                                |
| ------------------------- | :----: | ----------------------------------------------------------------------------------- |
| `/status`                 | `GET`  | 返回剩余内存 `heap`、IP、MAC、RSSI、`app_loaded`                                    |
| `/state`                  | `GET`  | 返回当前灯光状态（`on`、`r`、`g`、`b`、`led_val`）与最近学到的 `last_ir_hex`        |
| `/light`                  | `POST` | JSON：`{"on":true/false}`、`{"color":"#00ff88"}` 或 `{"r":0,"g":255,"b":136}`       |
| `/ir/learn`               | `POST` | JSON：`{"state":1}`，进入红外学习模式，按遥控器后从 `GET /state` 读取 `last_ir_hex` |
| `/ir/send`                | `POST` | JSON：`{"hex":"..."}`，通过 STM8 发射任意协议的红外十六进制帧                       |
| `/files`                  | `GET`  | 列出 SPIFFS 文件清单                                                                |
| `/ota/upload?file=<name>` | `POST` | 上传文件至 SPIFFS                                                                   |
| `/ota/delete?file=<name>` | `POST` | 删除 SPIFFS 中的指定文件                                                            |
| `/ota/reboot`             | `POST` | 重启 ESP8266                                                                        |
| `/eval`                   | `POST` | 执行 Lua 调试片段                                                                   |

## 目录结构

```text
ls034sl/
├── lua/
│   ├── main.lua         # 安全启动 + Wi-Fi + 端口 80 HTTP OTA 救援服务
│   ├── app.lua          # STM8S105 TL1 驱动（RGB 灯、NEC/原始红外收发、实体按键）
│   └── init.lua         # 独立 init.lua（仅串口擦除 SPIFFS 兜底刷机时使用）
├── tools/
│   ├── stock_ota.py     # 原厂首次纯局域网免拆 OTA（TCP:12346）
│   ├── ota.py           # 后续无线 HTTP OTA（自动维护 file.list 校验）
│   └── upload_repl.py   # 串口 Lua REPL 上传脚本（备用）
├── Makefile             # 常用刷机与状态检查快捷命令
└── flake.nix            # Nix 开发环境（esptool、python3+pyserial、curl）
```
