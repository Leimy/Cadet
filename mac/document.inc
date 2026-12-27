// A view on the owner's existing REPL. No second journal reader or writer.
@interface SpaceWindow : NSWindowController <NSTableViewDataSource,NSTableViewDelegate,NSWindowDelegate>
@property (nonatomic,weak) id<SpaceSession> sessionOwner;
@property (nonatomic,readonly) NSString *space;
- (instancetype)initWithOwner:(id<SpaceSession>)owner;
- (void)render:(NSDictionary *)state;
- (void)notice:(NSString *)text;
@end

@implementation SpaceWindow {
    BOOL needsRefresh;
    NSDictionary *model;
    NSArray<NSDictionary *> *rows;
    NSMutableSet<NSString *> *checked;
    NSTableView *grid;
    NSTextField *heading,*location,*summary,*explanation,*feedback;
    NSButton *newFork,*parentButton,*add,*edit,*remove,*calculate,*publish;
}
static NSTextField *docLabel(NSView *parent, NSRect frame, CGFloat size, NSFontWeight weight) {
    NSTextField *field=label(parent,frame,@"",[NSFont systemFontOfSize:size weight:weight]);
    field.autoresizingMask=NSViewWidthSizable;
    field.selectable=YES;
    return field;
}
- (NSButton *)action:(NSString *)title at:(CGFloat)x y:(CGFloat)y width:(CGFloat)width
            selector:(SEL)selector {
    NSButton *b=button(self.window.contentView,NSMakeRect(x,y,width,36),title,self,selector);
    b.autoresizingMask=y>500?NSViewMinYMargin|NSViewMinXMargin:NSViewMaxYMargin;
    return b;
}
- (instancetype)initWithOwner:(id<SpaceSession>)owner {
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,880,570)
         styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
         backing:NSBackingStoreBuffered defer:NO];
    self=[super initWithWindow:w];
    if (!self) return nil;
    _sessionOwner=owner;
    checked=[NSMutableSet set];
    w.contentView=[[StudioContent alloc] initWithFrame:w.contentView.bounds];
    w.delegate=self;
    w.contentMinSize=NSMakeSize(840,520);
    w.releasedWhenClosed=NO;
    [w center];
    NSView *v=w.contentView;
    heading=docLabel(v,NSMakeRect(24,522,460,32),23,NSFontWeightSemibold);
    location=docLabel(v,NSMakeRect(25,495,820,22),13,NSFontWeightRegular);
    heading.autoresizingMask=location.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin;
    location.textColor=NSColor.secondaryLabelColor;
    parentButton=[self action:@"Open parent" at:495 y:520 width:136 selector:@selector(parent:)];
    [self action:@"Refresh" at:634 y:520 width:100 selector:@selector(refresh:)];
    newFork=[self action:@"Fork…" at:737 y:520 width:123 selector:@selector(prompt:)];
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(20,209,840,274)];
    scroll.hasVerticalScroller=YES;
    scroll.hasHorizontalScroller=YES;
    scroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    grid=[[NSTableView alloc] initWithFrame:scroll.bounds];
    grid.style=NSTableViewStyleInset;
    grid.usesAlternatingRowBackgroundColors=YES;
    grid.rowHeight=34;
    grid.allowsColumnReordering=NO;
    grid.columnAutoresizingStyle=NSTableViewUniformColumnAutoresizingStyle;
    grid.target=self;
    grid.doubleAction=@selector(doubleClick:);
    for (NSArray *col in @[@[@"check",@"Send",@48],@[@"key",@"Field",@155],
                          @[@"base",@"At fork",@134],@[@"parent",@"Parent now",@136],
                          @[@"draft",@"My draft",@158],@[@"status",@"Review",@136]]) {
        NSTableColumn *column=[[NSTableColumn alloc] initWithIdentifier:col[0]];
        column.title=col[1];
        column.minWidth=[col[0] isEqual:@"check"]?44:90;
        column.width=[col[2] doubleValue];
        [grid addTableColumn:column];
    }
    grid.dataSource=self;
    grid.delegate=self;
    scroll.documentView=grid;
    [v addSubview:scroll];
    add=[self action:@"Add field…" at:17 y:162 width:115 selector:@selector(prompt:)];
    edit=[self action:@"Edit…" at:132 y:162 width:95 selector:@selector(prompt:)];
    remove=[self action:@"Remove…" at:227 y:162 width:110 selector:@selector(prompt:)];
    calculate=[self action:@"Recompute" at:466 y:162 width:397 selector:@selector(calculate:)];
    calculate.autoresizingMask=NSViewMinXMargin;
    summary=docLabel(v,NSMakeRect(25,126,825,26),15,NSFontWeightSemibold);
    explanation=docLabel(v,NSMakeRect(25,68,825,56),14,NSFontWeightRegular);
    explanation.textColor=NSColor.secondaryLabelColor;
    feedback=docLabel(v,NSMakeRect(25,10,600,46),13,NSFontWeightMedium);
    feedback.textColor=NSColor.secondaryLabelColor;
    publish=[self action:@"Publish selected" at:634 y:18 width:230 selector:@selector(publish:)];
    publish.autoresizingMask=NSViewMinXMargin;
    calculate.layer.backgroundColor=[NSColor.systemTealColor colorWithAlphaComponent:0.34].CGColor;
    return self;
}
- (NSString *)space { return model[@"name"]; }
- (void)invalidate { needsRefresh=YES; }
- (void)windowDidBecomeKey:(NSNotification *)n {
    if (needsRefresh && !self.window.attachedSheet) [self refresh:nil];
}
- (void)windowWillClose:(NSNotification *)n { [_sessionOwner closedSpace:self]; }
- (void)savePreview {
    NSString *path=NSProcessInfo.processInfo.environment[@"CADET_PREVIEW"];
    if (!path) return;
    NSView *v=self.window.contentView;
    [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}
- (void)testPublish:(NSString *)key {
    NSUInteger i=0;
    for (NSDictionary *row in rows) {
        if ([row[@"key"] isEqual:key] && [row[@"ready"] boolValue]) {
            NSButton *box=[grid viewAtColumn:0 row:i makeIfNecessary:YES];
            [box performClick:nil];
            [publish performClick:nil];
            return;
        }
        i++;
    }
    fprintf(stderr,"Missing publishable field\n");
}
- (void)notice:(NSString *)text { feedback.stringValue=text; feedback.toolTip=text; }
- (NSInteger)numberOfRowsInTableView:(NSTableView *)view { return rows.count; }
- (NSView *)tableView:(NSTableView *)view viewForTableColumn:(NSTableColumn *)col row:(NSInteger)i {
    NSDictionary *row=rows[i];
    NSString *key=col.identifier;
    if ([key isEqual:@"check"]) {
        if (![row[@"ready"] boolValue]) return nil;
        NSButton *box=[NSButton checkboxWithTitle:@"" target:self action:@selector(toggle:)];
        box.state=[checked containsObject:row[@"key"]]?NSControlStateValueOn:NSControlStateValueOff;
        box.tag=i;
        box.toolTip=[@"Publish only if selected · " stringByAppendingString:row[@"key"]];
        [box setAccessibilityLabel:box.toolTip];
        return box;
    }
    NSString *value=row[key] ?: @"";
    NSTextField *cell=[NSTextField labelWithString:value];
    cell.lineBreakMode=NSLineBreakByTruncatingTail;
    cell.toolTip=value;
    if ([key isEqual:@"key"]) cell.font=[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightMedium];
    if ([key isEqual:@"status"]) {
        cell.font=[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        if ([row[@"ready"] boolValue]) cell.textColor=NSColor.systemTealColor;
        else if ([value isEqual:@"stale"] || [value isEqual:@"deleted"] || [value isEqual:@"changed"] ||
                 [value isEqual:@"occupied"]) cell.textColor=NSColor.systemOrangeColor;
        else cell.textColor=NSColor.secondaryLabelColor;
    }
    return cell;
}
- (void)toggle:(NSButton *)sender {
    NSString *key=rows[sender.tag][@"key"];
    if (sender.state==NSControlStateValueOn) [checked addObject:key];
    else [checked removeObject:key];
    [self review];
}
- (void)tableViewSelectionDidChange:(NSNotification *)n { [self review]; }
- (NSDictionary *)selection {
    NSInteger i=grid.selectedRow;
    return i>=0 && i<rows.count?rows[i]:nil;
}
- (void)review {
    NSDictionary *r=[self selection];
    BOOL draft=[model[@"editable"] boolValue];
    edit.enabled=draft && [r[@"writable"] boolValue];
    remove.enabled=edit.enabled && [r[@"present"] boolValue];
    publish.enabled=checked.count>0;
    publish.layer.backgroundColor=[NSColor.systemTealColor colorWithAlphaComponent:publish.enabled?0.42:0.12].CGColor;
    publish.title=[NSString stringWithFormat:@"Publish selected (%lu)",checked.count];
    NSString *name=r[@"key"];
    summary.stringValue=name?[NSString stringWithFormat:@"%@   ·   %@",name,r[@"status"]]:@"No fields selected";
    BOOL stale=[r[@"status"] isEqual:@"stale"];
    if (stale) summary.stringValue=[NSString stringWithFormat:@"Why is %@ stale?",name];
    summary.textColor=stale?NSColor.systemOrangeColor:NSColor.labelColor;
    NSString *why=r[@"detail"];
    calculate.hidden=!draft || !r[@"source"];
    if (r[@"source"]) {
        BOOL fresh=[r[@"newFork"] boolValue];
        calculate.title=[NSString stringWithFormat:@"%@   ·   %@",
            fresh?@"Recompute in new fork…":@"Recompute…",
            r[@"sponsor"]?[NSString stringWithFormat:@"%@  ·  %@ left",r[@"sponsor"],r[@"left"]]:@"Choose sponsor"];
        calculate.toolTip=r[@"source"];
        if (!draft) why=[NSString stringWithFormat:@"%@  Fork to run this formula.\n%@",why ?: @"",r[@"source"]];
    }
    if (r[@"source"] && [r[@"newFork"] boolValue])
        why=[(why ?: @"") stringByAppendingString:@" Recompute uses a fresh fork of the parent. Your draft stays here."];
    explanation.stringValue=why ?: (draft?@"Edit a field in this fork. Check the changes you want to send to the parent.":
        [model[@"forkable"] boolValue]?@"Fork this Space to edit a working copy. The original stays intact until you publish.":
        @"This view is read only. Refresh to see the latest values.");
    explanation.toolTip=explanation.stringValue;
}
- (void)render:(NSDictionary *)state {
    NSString *chosen=[self selection][@"key"];
    BOOL same=[state[@"stamp"] isEqual:model[@"stamp"]];
    needsRefresh=NO;
    model=state;
    rows=state[@"rows"];
    if (!same) [checked removeAllObjects];
    else for (NSDictionary *row in rows)
        if (![row[@"ready"] boolValue]) [checked removeObject:row[@"key"]];
    BOOL draft=[state[@"editable"] boolValue];
    NSString *parent=state[@"parent"];
    heading.stringValue=self.space;
    self.window.title=[NSString stringWithFormat:@"%@  —  Cadet Space",self.space];
    location.stringValue=draft?[NSString stringWithFormat:@"Fork of %@    ·    Edits save to this draft    ·    Only checked fields publish",parent]:
        [state[@"forkable"] boolValue]?@"Original Space    ·    Fork to edit":@"Read-only Space";
    parentButton.hidden=!parent;
    newFork.hidden=![state[@"forkable"] boolValue];
    for (NSButton *b in @[add,edit,remove,publish]) b.hidden=!draft;
    for (NSString *k in @[@"check",@"base",@"parent"]) [grid tableColumnWithIdentifier:k].hidden=!draft;
    [grid tableColumnWithIdentifier:@"draft"].title=draft?@"My draft":@"Value";
    [grid reloadData];
    [grid sizeToFit];
    NSUInteger index=0;
    for (NSUInteger i=0;i<rows.count;i++) {
        if ([rows[i][@"key"] isEqual:chosen]) { index=i; break; }
        if (rows[i][@"source"] && (!rows[index][@"source"] || [rows[i][@"status"] isEqual:@"stale"])) index=i;
    }
    if (rows.count) [grid selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    [self notice:state[@"message"] ?: (draft?@"Check a field to publish it. Select its row for details.":@"")];
    [self review];
}
- (void)request:(NSString *)action fields:(NSArray *)fields {
    NSArray *parts=[@[action,self.space,model[@"stamp"] ?: @"0"] arrayByAddingObjectsFromArray:fields];
    [_sessionOwner requestSpace:parts from:self];
}
- (void)refresh:(id)sender { [self request:@"open" fields:@[]]; }
- (void)parent:(id)sender { [_sessionOwner requestSpace:@[@"open",model[@"parent"]] from:self]; }
- (void)calculate:(id)sender {
    NSDictionary *row=[self selection];
    if (!row[@"source"]) return;
    NSString *stamp=model[@"stamp"];
    NSAlert *alert=[NSAlert new];
    alert.messageText=[NSString stringWithFormat:@"Recompute %@%@",row[@"key"],
                       [row[@"newFork"] boolValue]?@" in a new fork":@""];
    alert.informativeText=@"Review the saved Fennel before running it on this Mac. The sponsor grants Lua instructions for this draft and session. Guest CPU balances stay separate.";
    NSView *form=[[NSView alloc] initWithFrame:NSMakeRect(0,0,410,182)];
    NSScrollView *code=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,112,410,70)];
    code.hasVerticalScroller=YES;
    code.borderType=NSBezelBorder;
    NSTextView *source=[[NSTextView alloc] initWithFrame:code.contentView.bounds];
    source.editable=NO;
    source.font=[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    source.string=row[@"source"];
    source.textContainer.widthTracksTextView=YES;
    source.autoresizingMask=NSViewWidthSizable;
    code.documentView=source;
    [form addSubview:code];
    docLabel(form,NSMakeRect(0,75,150,23),13,NSFontWeightMedium).stringValue=@"Sponsor";
    docLabel(form,NSMakeRect(0,40,150,23),13,NSFontWeightMedium).stringValue=@"Add instructions";
    NSTextField *payer=[NSTextField textFieldWithString:row[@"sponsor"] ?: @"billing"];
    payer.frame=NSMakeRect(155,75,245,25);
    payer.editable=!row[@"sponsor"];
    [form addSubview:payer];
    NSTextField *amount=[NSTextField textFieldWithString:[row[@"left"] integerValue]>0?@"0":@"5000"];
    amount.frame=NSMakeRect(155,40,245,25);
    [form addSubview:amount];
    payer.nextKeyView=amount;
    NSTextField *balance=docLabel(form,NSMakeRect(0,2,410,23),13,NSFontWeightRegular);
    balance.stringValue=[NSString stringWithFormat:@"%@ spent   ·   %@ left   ·   Maximum balance 1,000,000",row[@"spent"],row[@"left"]];
    balance.textColor=NSColor.secondaryLabelColor;
    alert.accessoryView=form;
    alert.window.initialFirstResponder=payer.editable?payer:amount;
    [alert addButtonWithTitle:@"Run once"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response!=NSAlertFirstButtonReturn) return;
        if (![stamp isEqual:self->model[@"stamp"]]) { [self notice:@"Refresh and review the function again."]; return; }
        [self request:@"calculate" fields:@[row[@"key"],payer.stringValue,amount.stringValue]];
    }];
}
- (void)publish:(id)sender {
    if (!checked.count) return;
    [self request:@"publish" fields:[checked.allObjects sortedArrayUsingSelector:@selector(compare:)]];
}
- (void)doubleClick:(id)sender {
    if (grid.clickedColumn>0 && edit.enabled) [self prompt:edit];
}
- (void)prompt:(NSButton *)sender {
    BOOL fork=sender==newFork, adding=sender==add, deleting=sender==remove;
    NSDictionary *row=[self selection];
    NSString *key=row[@"key"];
    NSString *stamp=model[@"stamp"];
    NSAlert *alert=[NSAlert new];
    alert.messageText=fork?@"Name your working copy":adding?@"Add a field":deleting?
        [NSString stringWithFormat:@"Remove %@ from this fork?",key]:[NSString stringWithFormat:@"Edit %@",key];
    alert.informativeText=fork?@"Use a new lowercase name, starting with a letter. Up to 40 letters, digits or hyphens.":
        deleting?@"The parent keeps its value until you publish this deletion.":
        @"Use an integer or a single token of letters, digits, hyphens or underscores (up to 240 characters).";
    NSTextField *field=[NSTextField textFieldWithString:@""], *input=[NSTextField textFieldWithString:@""];
    if (!deleting) {
        NSView *form=[[NSView alloc] initWithFrame:NSMakeRect(0,0,330,adding?72:32)];
        if (adding) {
            field.placeholderString=@"Field name";
            field.frame=NSMakeRect(0,38,330,26);
            [form addSubview:field];
            field.nextKeyView=input;
        }
        input.placeholderString=fork?@"Working copy name":@"Value";
        if (!fork && !adding && [row[@"present"] boolValue]) input.stringValue=row[@"draft"];
        input.frame=NSMakeRect(0,3,330,26);
        [form addSubview:input];
        alert.accessoryView=form;
        alert.window.initialFirstResponder=adding?field:input;
    }
    [alert addButtonWithTitle:fork?@"Create fork":deleting?@"Remove":@"Save to fork"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response!=NSAlertFirstButtonReturn) return;
        if (![stamp isEqual:self->model[@"stamp"]]) { [self notice:@"The document changed. Review it again."]; return; }
        if (fork) [self request:@"fork" fields:@[input.stringValue]];
        else if (deleting) [self request:@"remove" fields:@[key]];
        else [self request:adding?@"add":@"put" fields:@[adding?field.stringValue:key,input.stringValue]];
    }];
}
@end
