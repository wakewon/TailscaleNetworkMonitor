NAME = TailscaleNetworkMonitor
APP  = build/$(NAME).app
DEST = /Applications

$(APP): main.m Info.plist Makefile
	mkdir -p $(APP)/Contents/MacOS
	cp Info.plist $(APP)/Contents/
	clang -Os -fobjc-arc -Wall -Wextra -mmacosx-version-min=14.4 -framework Cocoa \
		main.m -o $(APP)/Contents/MacOS/$(NAME)
	codesign --force --sign - $(APP)

run: $(APP)
	-pkill -x $(NAME)
	open -n $(APP)

install: $(APP)
	-pkill -x $(NAME)
	rm -rf $(DEST)/$(NAME).app
	cp -R $(APP) $(DEST)/
	open -n $(DEST)/$(NAME).app

uninstall:
	-pkill -x $(NAME)
	rm -rf $(DEST)/$(NAME).app

clean:
	rm -rf build

.PHONY: run install uninstall clean
