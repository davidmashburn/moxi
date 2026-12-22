// AppKit text projection, accessibility, and field-editor protocol test support.
#import "macos_window_replay.m"
#import "../spatial/api.h"

// Replay annotation outlines the queried substring, never an IME candidate UI.
void moxi_text_replay_capture_text_range(const char *path, int start, int length) {
  id<NSTextInputClient> client = moxi_canvas;
  if (!moxi_canvas.composedCharacterRect)
    client = (NSTextView *)moxi_canvas.nativeTextEditor.currentEditor;
  assert(client);
  NSRect screen = [client firstRectForCharacterRange:NSMakeRange(start,length) actualRange:NULL];
  NSRect rect = [moxi_canvas convertRect:[moxi_window convertRectFromScreen:screen] fromView:nil];
  assert(!NSIsEmptyRect(rect));
  NSBox *outline = [[NSBox alloc] initWithFrame:NSInsetRect(rect,-1,-1)];
  outline.boxType = NSBoxCustom;
  outline.borderColor = NSColor.systemYellowColor;
  outline.borderWidth = 1;
  outline.fillColor = NSColor.clearColor;
  [moxi_canvas addSubview:outline];
  assert(moxi_replay_capture(path));
  [outline removeFromSuperview];
}
// Protocol callbacks are synthetic evidence, not physical IME acceptance.
void moxi_text_replay_marked_text(void) {
  [moxi_canvas setMarkedText:@"試" selectedRange:NSMakeRange(1,0) replacementRange:NSMakeRange(NSNotFound,0)];
  assert([moxi_canvas hasMarkedText]);
  assert([moxi_canvas markedRange].length==1);
  [moxi_canvas unmarkText];
  assert(![moxi_canvas hasMarkedText]);
}
void moxi_text_replay_insert_text(const char *text) { [moxi_canvas insertText:[NSString stringWithUTF8String:text] replacementRange:NSMakeRange(NSNotFound,0)]; }
double moxi_text_replay_caret_position(int axis) {
  NSRect r=[moxi_canvas firstRectForCharacterRange:NSMakeRange(0,0) actualRange:NULL];
  NSRect w=[moxi_window convertRectFromScreen:r];
  NSRect local=[moxi_canvas convertRect:w fromView:nil];
  return axis==0 ? local.origin.x : local.origin.y;
}
int moxi_text_replay_has_accessibility(void) {
  return moxi_canvas.accessibilityChildren.count != 0 || moxi_canvas.accessibilityFocusedUIElement != nil;
}

int moxi_text_replay_visible_control_roles(void) {
  assert(moxi_canvas.nativeTextEditor!=nil);
  int roles=0;
  for (MoxiAccessibilityElement *e in [moxi_canvas accessibilityChildren]) {
    NSString *role=[e accessibilityRole];
    if([role isEqualToString:NSAccessibilityTextFieldRole]) roles|=1;
    if([role isEqualToString:NSAccessibilityButtonRole]) roles|=2;
    if([role isEqualToString:NSAccessibilitySliderRole]) roles|=4;
  }
  for(int i=0;i<moxi_accessibility_count;i++) {
    NSRect expected=NSAccessibilityFrameInView(moxi_canvas,moxi_accessibility_frames[i]);
    assert(NSEqualRects(moxi_accessibility_elements[i].accessibilityFrame,expected));
  }
  assert([moxi_canvas firstRectForCharacterRange:NSMakeRange(0,0) actualRange:NULL].size.height>0);
  return roles;
}
uint64_t moxi_text_replay_editor_identity(void) { return (uint64_t)(__bridge void *)moxi_canvas.nativeTextEditor; }
void moxi_text_replay_clear_events(void) { moxi_reset_event_queue(); }

void moxi_text_replay_check_field_protocol(void) {
  NSTextView *editor=(NSTextView *)[moxi_window fieldEditor:YES forObject:moxi_canvas.nativeTextEditor];
  assert(editor && moxi_window.firstResponder==editor);
  assert(!moxi_canvas.composedCharacterRect);
  NSRange served;
  NSRect screen = [editor firstRectForCharacterRange:NSMakeRange(3,2) actualRange:&served];
  NSRect local = [moxi_canvas convertRect:[moxi_window convertRectFromScreen:screen] fromView:nil];
  NSRect field = [moxi_canvas.nativeTextEditor convertRect:moxi_canvas.nativeTextEditor.visibleRect toView:moxi_canvas];
  assert(NSEqualRanges(served,NSMakeRange(3,2)) && NSContainsRect(field,local));
  fprintf(stderr,"SCREEN_RANGE 3+2 field-editor=(%.2f %.2f %.2f %.2f)\n",
          NSMinX(local),NSMinY(local),NSWidth(local),NSHeight(local));
  NSString *before=[editor.string copy];
  [editor setSelectedRange:NSMakeRange(0,editor.string.length)];
  NSPasteboard *board=[NSPasteboard pasteboardWithUniqueName];
  assert(editor.selectedRange.length>0);
  assert([editor writeSelectionToPasteboard:board types:editor.writablePasteboardTypes]);
  assert([[board stringForType:NSPasteboardTypeString] isEqualToString:before]);
  assert([editor readSelectionFromPasteboard:board]);
  assert([editor.string isEqualToString:before]);
  [board releaseGlobally];
  [editor setSelectedRange:NSMakeRange(editor.string.length,0)];
  [editor setMarkedText:@"試" selectedRange:NSMakeRange(1,0) replacementRange:NSMakeRange(NSNotFound,0)];
  assert(editor.hasMarkedText);
  [editor insertText:@"" replacementRange:editor.markedRange];
  assert(!editor.hasMarkedText && [editor.string isEqualToString:before]);
  puts("PASS native NSTextView selection / named AppKit clipboard / marked-text protocol; synthetic only");
}

// Replay oracle: independently project all four corners of the field editor's
// measured range, then compare in destination screen coordinates.
void moxi_text_replay_check_projected_range(uint64_t view, uint64_t source, int visible) {
  MoxiCanvasView *destination = moxi_canvas;
  for (NSValue *value in @[[NSValue valueWithRange:NSMakeRange(0,0)],
                           [NSValue valueWithRange:NSMakeRange(3,2)]]) {
    NSRange request = value.rangeValue;
    NSRange actual;
    NSRect result = [destination firstRectForCharacterRange:request actualRange:&actual];
    assert(destination == moxi_canvas);
    if (!visible) {
      assert(NSEqualRects(result, NSZeroRect) && actual.location == NSNotFound);
      continue;
    }
    __attribute__((cleanup(moxi_restore_context))) MoxiWindowState *previous = moxi_active_context;
    assert(moxi_window_select_instance(source));
    NSTextView *editor = (NSTextView *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && editor == moxi_window.firstResponder);
    NSRange served;
    NSRect src = [editor firstRectForCharacterRange:request actualRange:&served];
    NSRect local = [moxi_canvas convertRect:[moxi_window convertRectFromScreen:src] fromView:nil];
    NSRect dest = [destination convertRect:[destination.window convertRectFromScreen:result] fromView:nil];
    double xmin=INFINITY, xmax=-INFINITY, ymin=INFINITY, ymax=-INFINITY;
    for (int i=0;i<4;i++) {
      double x = i&1 ? NSMaxX(local) : NSMinX(local);
      double y = i&2 ? NSMaxY(local) : NSMinY(local);
      double px = ms_panel_project(view,x,y,0), py = ms_panel_project(view,x,y,1);
      xmin=fmin(xmin,px); xmax=fmax(xmax,px);
      ymin=fmin(ymin,py); ymax=fmax(ymax,py);
    }
    fprintf(stderr,"WORLD_RANGE %lu+%lu source=(%.2f %.2f %.2f %.2f) destination=(%.2f %.2f %.2f %.2f)\n",
            (unsigned long)request.location,(unsigned long)request.length,
            NSMinX(local),NSMinY(local),NSWidth(local),NSHeight(local),
            NSMinX(dest),NSMinY(dest),NSWidth(dest),NSHeight(dest));
    assert(NSEqualRanges(served,actual) && NSEqualRanges(request,actual));
    assert(fabs(NSMinX(dest)-xmin)<0.01 && fabs(NSMinY(dest)-ymin)<0.01);
    assert(fabs(NSMaxX(dest)-xmax)<0.01 && fabs(NSMaxY(dest)-ymax)<0.01);
  }
}
