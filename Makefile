.PHONY: stock-ota ota status state

DEVICE_IP ?= 192.168.2.218
LOCAL_IP  ?= 192.168.2.247
PORT      ?= 18080

# First-time zero-disassembly LAN OTA from stock firmware (TCP:12346)
stock-ota:
	python3 tools/stock_ota.py $(DEVICE_IP) $(LOCAL_IP) $(PORT) lua/main.lua lua/app.lua

# Subsequent LAN HTTP OTA updates (HTTP :80)
ota:
	python3 tools/ota.py $(DEVICE_IP) lua/main.lua lua/app.lua --reboot

status:
	curl -sS http://$(DEVICE_IP)/status && echo

state:
	curl -sS http://$(DEVICE_IP)/state && echo
