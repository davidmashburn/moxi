// Headless regression: creates hidden windows, calls captured local-monitor and
// responder callbacks directly, and never posts input or installs a real monitor.
// clang -fobjc-arc -fblocks -I native -I native/tests \
//   native/tests/macos_shortcut_dispatch.m -framework Cocoa -framework CoreText \
//   -framework QuartzCore -o /path/to/private/shortcut-dispatch
// Exit 0: portable and raw registrations pass. Exit 1: portable binding miss.
#import <Cocoa/Cocoa.h>
#include <assert.h>
static NSEvent *(^captured)(NSEvent *);
static int installs;
@interface NSEvent (TrialCapture)
+ (id)trial_capture:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *))handler;
+ (void)trial_remove:(id)token;
@end
@implementation NSEvent (TrialCapture)
+ (id)trial_capture:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *))handler {
    assert(mask == NSEventMaskKeyDown); captured=[handler copy]; installs++; return @1;
}
+ (void)trial_remove:(id)token { (void)token; captured=nil; }
@end
#define addLocalMonitorForEventsMatchingMask trial_capture
#define removeMonitor trial_remove
#import "macos_window_offscreen_replay.m"
#undef addLocalMonitorForEventsMatchingMask
#undef removeMonitor
@interface TrialTarget : NSObject
@property int count;
- (void)hit:(id)sender;
@end
@implementation TrialTarget
- (void)hit:(id)sender { (void)sender; self.count++; }
@end
static int checks, failures;
static void check(BOOL ok, const char *name) {
    checks++; if (!ok) { failures++; printf("FAIL %s\n",name); }
}
static NSEventModifierFlags flags(int m) {
    return (m&MOXI_MOD_COMMAND?NSEventModifierFlagCommand:0) |
        (m&MOXI_MOD_CONTROL?NSEventModifierFlagControl:0) |
        (m&MOXI_MOD_SHIFT?NSEventModifierFlagShift:0) |
        (m&MOXI_MOD_OPTION?NSEventModifierFlagOption:0);
}
static NSEvent *ev(NSString *chars, NSString *logical, unsigned short code, int m, BOOL repeat) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags(m)
        timestamp:0 windowNumber:moxi_window.windowNumber context:nil characters:chars
        charactersIgnoringModifiers:logical isARepeat:repeat keyCode:code];
}
static void drain(void) { while (moxi_window_poll_event()) {} }
static BOOL keyOnce(int key, int m) {
    BOOL ok=moxi_window_poll_event()==MOXI_EVENT_KEY_DOWN && moxi_window_event_key()==key &&
        moxi_window_event_modifiers()==m;
    return ok && moxi_window_poll_event()==0;
}
int main(void) { @autoreleasepool {
    moxi_window_open("Trial 22 hidden",320,140,0,0,0,0,0,0);
    assert(!NSApp.active && !moxi_window.visible && NSApp.activationPolicy==NSApplicationActivationPolicyProhibited);
    drain();
    for(int m=0;m<16;m++) moxi_window_bind_key('z',m);
    moxi_window_bind_key('z',MOXI_MOD_COMMAND);
    check(installs==1,"duplicate registration installs one monitor");
    NSString *variants[] = {@"x",@"Z",@"Ω",@"",@"zz"};
    for(int m=0;m<16;m++) for(int repeat=0;repeat<2;repeat++) for(int v=0;v<5;v++) {
        NSEvent *e=ev(variants[v],v%2?@"Z":@"z",(unsigned short)(v*21),m,repeat);
        check(captured(e)==nil && keyOnce('z',m),"logical binding wins disagreement exactly once");
    }
    NSEvent *unbound=ev(@"z",@"q",6,0,NO);
    check(captured(unbound)==unbound && moxi_window_event_queue_depth()==0,"hardware/characters alone cannot match");
    for(int k=0;k<2;k++) {
        int key=k?MOXI_KEY_ESCAPE:MOXI_KEY_ENTER;
        moxi_window_bind_key(key,0);
        unichar c=(unichar)key; NSString *s=[NSString stringWithCharacters:&c length:1];
        check(captured(ev(@"x",s,99,0,NO))==nil && keyOnce(key,0),"registered Enter/Escape");
    }
    check(captured(ev(@"z",@"zz",6,0,NO))!=nil && !moxi_window_event_queue_depth(),"multicharacter logical input passes through");
    check(captured(ev(@"z",@"",6,0,NO))!=nil && !moxi_window_event_queue_depth(),"empty logical input passes through");
    // Actual menu dispatch, called only after the captured local monitor lets an event through.
    TrialTarget *target=[TrialTarget new]; NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Trial"];
    menu.autoenablesItems=NO;
    for(NSString *s in @[@"z",@"q"]) { NSMenuItem *item=[menu addItemWithTitle:s action:@selector(hit:) keyEquivalent:s]; item.target=target; }
    NSEvent *bound=ev(@"z",@"z",6,MOXI_MOD_COMMAND,NO);
    NSEvent *out=captured(bound); if(out) [menu performKeyEquivalent:out];
    check(target.count==0 && keyOnce('z',MOXI_MOD_COMMAND),"bound shortcut consumes before menu exactly once");
    unbound=ev(@"q",@"q",12,MOXI_MOD_COMMAND,NO); out=captured(unbound);
    check(out==unbound && [menu performKeyEquivalent:out] && target.count==1 && !moxi_window_event_queue_depth(),"unbound menu equivalent keeps its route");
    // A real standard AppKit text view, with no window activation or posted input.
    NSTextView *editor=[[NSTextView alloc] initWithFrame:NSMakeRect(0,0,200,40)];
    editor.string=@""; out=captured(ev(@"q",@"q",12,0,NO)); if(out) [editor keyDown:out];
    check([editor.string isEqualToString:@"q"] && !moxi_window_event_queue_depth(),"unbound standard text keyDown inserts text");
    out=captured(ev(@"z",@"z",6,0,NO)); if(out) [editor keyDown:out];
    check([editor.string isEqualToString:@"q"] && keyOnce('z',0),"bound key does not also insert text");
    // A real Moxi single-line field editor receives an unmatched event normally.
    moxi_window_begin_frame();
    moxi_window_text_editor_key(77);
    moxi_window_set_text_input_at(0, "abc",10,10,200,30,1,1,1,1,0,0,0,1,0,14,0,1,2,1,2,"",0,0);
    moxi_window_end_frame(); drain();
    NSTextView *native=(NSTextView *)moxi_window.firstResponder;
    check([native isKindOfClass:NSTextView.class] && (id)native!=(id)moxi_canvas,"Moxi native field owns focus");
    out=captured(ev(@"q",@"q",12,0,NO)); if(out) [native keyDown:out];
    check([native.string isEqualToString:@"aqc"],"unbound Moxi field keyDown inserts at selection");
    check(moxi_window_poll_event()==MOXI_EVENT_TEXT_INPUT && moxi_window_event_target()==77 && moxi_window_poll_event()==0,"Moxi native field emits one normal text event");
    out=captured(ev(@"z",@"z",6,0,NO)); if(out) [native keyDown:out];
    check([native.string isEqualToString:@"aqc"] && keyOnce('z',0),"bound Moxi field event emits one key without text mutation");
    [moxi_canvas hideNativeTextEditor]; moxi_active_text_input_index=-1;
    [moxi_window makeFirstResponder:moxi_canvas]; drain();
    NSEvent *windowless=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"z" charactersIgnoringModifiers:@"z" isARepeat:NO keyCode:6];
    check(captured(windowless)==windowless && !moxi_window_event_queue_depth(),"windowless event passes through");
    MoxiWindowState *owner=moxi_current_context(); owner->retired=YES;
    NSEvent *retired=ev(@"z",@"z",6,0,NO);
    check(captured(retired)==retired && !moxi_window_event_queue_depth(),"retired owner passes through"); owner->retired=NO;
    // Existing canvas normalization defines the portable key values.
    unichar special[]={NSLeftArrowFunctionKey,NSRightArrowFunctionKey,NSUpArrowFunctionKey,NSDownArrowFunctionKey,NSHomeFunctionKey,NSEndFunctionKey,NSF2FunctionKey,NSPageUpFunctionKey,NSPageDownFunctionKey,NSF6FunctionKey};
    int portable[]={MOXI_KEY_LEFT,MOXI_KEY_RIGHT,MOXI_KEY_UP,MOXI_KEY_DOWN,MOXI_KEY_HOME,MOXI_KEY_END,MOXI_KEY_F2,MOXI_KEY_PAGE_UP,MOXI_KEY_PAGE_DOWN,MOXI_KEY_F6};
    int specialFailures=0;
    for(int i=0;i<10;i++) {
        NSString *s=[NSString stringWithCharacters:&special[i] length:1];
        moxi_window_bind_key(portable[i],MOXI_MOD_COMMAND);
        for(int r=0;r<2;r++) {
            BOOL ok=captured(ev(@"x",s,6,MOXI_MOD_COMMAND,r))==nil && keyOnce(portable[i],MOXI_MOD_COMMAND);
            if(!ok) specialFailures++; drain();
        }
        NSEvent *plain=ev(s,s,6,0,NO);
        check(captured(plain)==plain && !moxi_window_event_queue_depth(),"unbound special-key modifier combination passes through");
        [moxi_canvas keyDown:plain];
        check(keyOnce(portable[i],0),"canvas normalizes special key control");
    }
    // Raw AppKit registrations retain precedence when both representations exist.
    for(int i=0;i<10;i++) {
        NSString *s=[NSString stringWithCharacters:&special[i] length:1];
        moxi_window_bind_key(special[i],MOXI_MOD_COMMAND);
        for(int repeat=0;repeat<2;repeat++)
            check(captured(ev(@"x",s,99,MOXI_MOD_COMMAND,repeat))==nil && keyOnce(special[i],MOXI_MOD_COMMAND),"explicit raw AppKit binding compatibility");
    }
    printf("SUMMARY checks=%d failures=%d special_binding_failures=%d/20 monitor_installs=%d inactive=%d hidden=%d\n",checks,failures,specialFailures,installs,!NSApp.active,!moxi_window.visible);
    moxi_window_close();
    return failures?2:specialFailures?1:0;
} }
