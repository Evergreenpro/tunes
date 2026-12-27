TARGET := iphone:clang:10.3:10.0
ARCHS = armv7
GO_EASY_ON_ME = 1
INSTALL_TARGET_PROCESSES = OpenMusic
include $(THEOS)/makefiles/common.mk
APPLICATION_NAME = OpenMusic
OPUS = deps/opus
-include $(OPUS)/celt_sources.mk
-include $(OPUS)/silk_sources.mk
-include $(OPUS)/opus_sources.mk
OpenMusic_FILES = main.m Audio.m Scrobbler.m Convert.m KDE.m mp4audio.c deps/ogg/src/bitwise.c deps/ogg/src/framing.c
OpenMusic_FILES += $(addprefix $(OPUS)/,$(CELT_SOURCES) $(SILK_SOURCES) $(SILK_SOURCES_FLOAT) $(OPUS_SOURCES) $(OPUS_SOURCES_FLOAT))
OpenMusic_FILES += $(addprefix deps/opusfile/src/,info.c internal.c opusfile.c stream.c)
OpenMusic_CODESIGN_FLAGS = -Sentitlements.xml
OpenMusic_FRAMEWORKS = UIKit AVFoundation MediaPlayer CoreMedia CoreText QuartzCore CoreGraphics Security
# This SDK omits some armv7 system symbols; the iPhone supplies them at launch.
OpenMusic_LDFLAGS = -Wl,-U,___divdi3 -Wl,-U,___divsi3 -Wl,-U,___fixunsdfdi -Wl,-U,___fixunssfdi -Wl,-U,___floatdidf -Wl,-U,___floatdisf -Wl,-U,___floatundidf -Wl,-U,___fixdfdi -Wl,-U,___fixunsdfdi -Wl,-U,___fixsfdi -Wl,-U,___floatdidf -Wl,-U,___floatdisf -Wl,-U,___floatundidf -Wl,-U,___modsi3 -Wl,-U,___umodsi3 -Wl,-U,___moddi3 -Wl,-U,___umoddi3 -Wl,-U,___udivdi3 -Wl,-U,___udivsi3 -Wl,-U,_objc_msgSend_stret -Wl,-U,__Unwind_SjLj_Register -Wl,-U,__Unwind_SjLj_Resume -Wl,-U,__Unwind_SjLj_Unregister 
OpenMusic_CFLAGS = -O3 -DOPUS_BUILD -DUSE_ALLOCA -DHAVE_LRINTF -Ideps -Ideps/ogg/include -I$(OPUS)/include -I$(OPUS)/celt -I$(OPUS)/silk -I$(OPUS)/silk/float -Ideps/opusfile/include
main.m_CFLAGS = -fobjc-arc
Audio.m_CFLAGS = -fobjc-arc
Scrobbler.m_CFLAGS = -fobjc-arc
Convert.m_CFLAGS = -fobjc-arc
KDE.m_CFLAGS = -fobjc-arc
include $(THEOS_MAKE_PATH)/application.mk
after-install::
	install.exec "uicache"
