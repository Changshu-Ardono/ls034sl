# LifeSmart 超级碗闪联版 LS034SL

这套 Lua 固件让超级碗在局域网内独立工作，支持 RGB 氛围灯、红外学习与发射、实体按键和 Home Assistant 接入。首次刷写和日常更新均可通过 Wi-Fi 完成，无需拆机或连接云端。

固件保留原厂 NodeMCU 和 STM8 驱动。ESP8266EX 负责联网与 HTTP 服务，STM8S105 驱动 19 颗 RGB 灯珠、9 颗红外发射管和 1 颗红外接收管。两个芯片通过 UART0 通信，使用 TL1 协议和 `115200 8N1` 串口参数。实体按键接在 ESP8266 的 GPIO5，短按切换灯光并记忆上次颜色。

> AI in, AI out；本文档由 AI 编写，因此建议使用 AI 执行刷写工作。

## 首次刷写

准备一台能运行 Python 3、Make 和 curl 的电脑。下列命令使用 fish 语法，均在仓库根目录执行。使用 Nix 时可先运行 `nix develop -c fish`。

### 1. 连接临时热点

创建一个 2.4 GHz 热点，名称为 `LifeSmart_AP`，密码为 `12345678`，加密方式为 WPA2-PSK。给未配网的超级碗通电，在 DHCP 租约中找到 `NODE-XXXXXX`。

让电脑和超级碗能够互相访问。下面的两个示例地址分别替换为超级碗和电脑在该网络中的实际地址。

```fish
set device 192.168.1.120
set local_ip 192.168.1.100
make stock-ota DEVICE_IP=$device LOCAL_IP=$local_ip
```

电脑通过 TCP 12346 向原厂固件下发升级请求。超级碗从电脑的临时 HTTP 服务拉取 `file.list`、`main.lua` 和 `app.lua`。若下载超时，检查热点的客户端隔离设置以及电脑防火墙是否允许设备访问 TCP 18080。

### 2. 配置日常使用的 Wi-Fi

等待设备重启，先用 `curl "http://$device/status"` 确认 HTTP 服务已启动。将下面的名称和密码换成实际值，保留 Lua 表的格式。

```fish
curl -fsS "http://$device/ota/upload?file=wifi.conf" \
  --data-binary '{SSID="你的 Wi-Fi 名称",Key="你的 Wi-Fi 密码"}'
curl -fsS -X POST "http://$device/ota/reboot"
```

在目标网络的 DHCP 租约中找到超级碗，更新终端里的设备地址。确认能访问后即可关闭临时热点。

```fish
set device 192.168.2.120
curl -fsS "http://$device/status"
curl -fsS "http://$device/state"
```

- `app_loaded: true` 表示应用已启动。若为 `false`，查看 `app_err`。
- `state.confirmed: true` 表示已收到 STM8 的灯光状态。此时可读取 `state.on` 和 `state.led_val`。

## 接入 Home Assistant

请自行请求 Coding Agent 接入。

## HTTP 接口

设备通过 TCP 80 提供 HTTP 服务。灯光和红外操作使用 JSON 请求体。

| 方法 | 路径                      | 用途                                                            |
| ---- | ------------------------- | --------------------------------------------------------------- |
| GET  | `/status`                 | 查看 IP、MAC、RSSI、剩余内存、应用加载与救援状态                |
| GET  | `/state`                  | 读取设备标识、灯光状态、修订号和最近收到的红外帧                |
| GET  | `/events?rev=N`           | 等待状态变化，返回与 `/state` 相同格式的快照                    |
| POST | `/light`                  | 开关或调色，支持 `on`、`color`、`val` 或 `r/g/b`                |
| POST | `/ir/learn`               | 使用 `{"state":1}` 开始学习，按遥控器后读取 `state.last_ir_hex` |
| POST | `/ir/send`                | 使用 `{"hex":"..."}` 发射 STM8 格式的红外帧                     |
| GET  | `/files`                  | 列出 SPIFFS 文件                                                |
| POST | `/ota/upload?file=文件名` | 将请求体写入指定文件                                            |
| POST | `/ota/delete?file=文件名` | 删除指定文件                                                    |
| POST | `/ota/reboot`             | 重启 ESP8266                                                    |
| POST | `/eval`                   | 执行 Lua 调试代码                                               |

### 灯光控制与回读

```fish
curl -fsS "http://$device/light" -H 'Content-Type: application/json' -d '{"color":"#00ff88"}'
curl -fsS "http://$device/state"
```

`POST /light` 返回成功表示请求已提交。应用在启动时、写入后和运行期间用 `mep.mep_tl1get(1)` 查询 STM8。等到 `state.confirmed` 为真且 `state.led_val` 与目标值相符，才可确认输出已更新。上例的目标值是十进制 `65416`。未确认时应显示状态未知。回读反映控制器的输出，设备没有光学传感器。

## 更新与恢复

仅修改 `lua/app.lua` 时使用应用更新工具。它先核对启动程序、在设备上试编译备用文件，然后更新应用和校验清单，重启后检查 STM8 回读。期间应用会短暂停止，`main.lua` 和 `u_main.lua` 保持不变。

```fish
python3 tools/update_app.py $device lua/app.lua
```

需要同时更新启动程序和应用时，运行 `make ota DEVICE_IP=$device`。该操作会覆盖 HTTP 救援程序及其备用副本，刷写前应确认有独立可用的恢复途径。

### 应用无法启动时

`main.lua` 先启动 Wi-Fi 与 HTTP 救援服务，约 3 秒后再加载 `app.lua`。如果应用加载失败，先检查 `/status` 中的 `app_err`。开机约 25 秒后仍未取得 IP 时，设备会开启无密码热点 `LS034SL-Rescue`。

默认配置允许局域网客户端直接调用调试和更新接口，请仅在可信网络使用。配套 HA 集成和应用更新工具均按无令牌配置工作。

若自行配置了 `auth.conf`，常规请求可通过 `X-Token` 或 `Authorization: Bearer` 提交令牌。`/status` 始终可读。开机前 30 秒内可直接访问 `/ota/*`。应用正常运行时，长按实体按键约 5 秒，灯变蓝后可直接访问 `/ota/*` 60 秒。
