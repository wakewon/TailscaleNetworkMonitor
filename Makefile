NAME = TailscaleNetworkMonitor
APP  = build/$(NAME).app
DEST = /Applications
ICONS = Resources/Assets.car Resources/AppIcon.icns
WIDGET = $(APP)/Contents/PlugIns/RouteActivity.appex
ARCH = $(shell uname -m)
TARGET = -target $(ARCH)-apple-macosx14.4
SWIFT = swiftc -swift-version 5 -parse-as-library -Osize -whole-module-optimization
LIVE_ACTIVITIES ?= $(shell xcrun --sdk macosx --show-sdk-version | awk -F. '{print ($$1 > 27 || ($$1 == 27 && $$2 >= 3)) ? 1 : 0}')
ifeq ($(LIVE_ACTIVITIES),1)
SWIFT += -D LIVE_ACTIVITIES
endif

all: $(APP)/Contents/_CodeSignature/CodeResources

# SDK 变化时也重新组装，避免旧的插件或签名残留。
$(APP)/Contents/_CodeSignature/CodeResources: main.m Info.plist Makefile $(ICONS) Routes.swift RouteController.swift NativeActivity.swift LiveActivity/* build/mode-$(LIVE_ACTIVITIES)
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp Info.plist $(APP)/Contents/
	cp $(ICONS) $(APP)/Contents/Resources/
	$(SWIFT) $(TARGET) -module-name MonitorUI -emit-module-path build/MonitorUI.swiftmodule -emit-object -emit-objc-header \
		-emit-objc-header-path build/MonitorUI.h -o build/MonitorUI.o Routes.swift RouteController.swift NativeActivity.swift
	clang -Os -fobjc-arc -Wall -Wextra $(TARGET) -Ibuild -c main.m -o build/main.o
	swiftc $(TARGET) -framework Cocoa build/main.o build/MonitorUI.o -o $(APP)/Contents/MacOS/$(NAME)
ifeq ($(LIVE_ACTIVITIES),1)
	mkdir -p $(WIDGET)/Contents/MacOS
	cp LiveActivity/Info.plist $(WIDGET)/Contents/
	$(SWIFT) -target $(ARCH)-apple-macosx27.3 -application-extension -Xlinker -e -Xlinker _NSExtensionMain \
		Routes.swift LiveActivity/RouteWidget.swift -o $(WIDGET)/Contents/MacOS/RouteActivity
	codesign --force --sign - --entitlements LiveActivity/RouteActivity.entitlements $(WIDGET)
else
	plutil -remove NSSupportsLiveActivities $(APP)/Contents/Info.plist
endif
	codesign --force --sign - $(APP)
	touch $(APP)

build/mode-%:
	mkdir -p build
	rm -f build/mode-0 build/mode-1
	touch $@

test:
	mkdir -p build
	$(SWIFT) $(TARGET) Routes.swift Tests/RoutesTests.swift -o build/RoutesTests
	build/RoutesTests

run: all
	-pkill -x $(NAME)
	open -n $(APP)

# WidgetKit 会保留旧版扩展进程，更新时仅停止本应用已安装的副本。
STOP_WIDGET = pkill -f '^$(DEST)/$(NAME)[.]app/Contents/PlugIns/RouteActivity[.]appex/Contents/MacOS/RouteActivity( |$$)'

install: all
	-pkill -x $(NAME)
	-$(STOP_WIDGET)
	rm -rf $(DEST)/$(NAME).app
	cp -R $(APP) $(DEST)/
	open -n $(DEST)/$(NAME).app --args --background

uninstall:
	-pkill -x $(NAME)
	-$(STOP_WIDGET)
	rm -rf $(DEST)/$(NAME).app

clean:
	rm -rf build

.PHONY: all test run install uninstall clean
