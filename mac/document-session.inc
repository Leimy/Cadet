// One outstanding owner request. Use the REPL's normal serialized command
// stream, so a document never races another writer with an old journal.
- (void)closedSpace:(SpaceWindow *)source {
    [documents removeObjectForKey:source.space];
}
- (void)documentError:(NSString *)message from:(SpaceWindow *)source {
    if (scenePeer) { scenePeer=nil; window.subtitle=@"Scene unavailable"; }
    if (orbitTest) { [self finishFarm:NO output:message]; return; }
    if (source) [source notice:message];
    else [self append:[message stringByAppendingString:@"\n>> "]];
    if (smoke) fprintf(stderr,"Document error: %s\n",message.UTF8String);
}
- (void)requestSpace:(NSArray<NSString *> *)parts from:(SpaceWindow *)source {
    if (guestMode) {
        [self macTool:^{ [self requestSpace:parts from:source]; }];
        return;
    }
    if (!replReady || waiting || browsing || documentReply || !repl.running) {
        [self documentError:@"Finish the current Fennel command first." from:source]; return;
    }
    // Every argument is a quoted token. Reject all punctuation that could
    // terminate the string or introduce a Fennel escape or new expression.
    NSCharacterSet *invalid=[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"].invertedSet;
    NSMutableString *command=[NSMutableString stringWithString:@"(c.document-json"];
    for (NSString *token in parts) {
        if (!token.length || token.length>240 || [token rangeOfCharacterFromSet:invalid].location!=NSNotFound) {
            [self documentError:@"Use 1–240 letters, digits, underscores or hyphens." from:source]; return;
        }
        [command appendFormat:@" \"%@\"",token];
    }
    [command appendString:@")"];
    documentSource=source;
    documentReply=[NSMutableString string];
    [self sendForm:command];
}
// Exercise the same UI controls and reply path on a disposable guest.
- (void)testDocument:(SpaceWindow *)doc state:(NSDictionary *)state {
    NSDictionary *total=nil;
    for (NSDictionary *row in state[@"rows"]) if ([row[@"key"] isEqual:@"total"]) total=row;
    switch (documentStage++) {
        case 0:
            if (![total[@"status"] isEqual:@"stale"] || ![total[@"detail"] containsString:@"6 → 8"]) break;
            [doc savePreview];
            if (!total[@"source"] || ![total[@"newFork"] boolValue]) break;
            [doc calculate:nil];
            [doc.window endSheet:doc.window.attachedSheet returnCode:NSAlertFirstButtonReturn];
            return;
        case 1:
            if (![total[@"draft"] isEqual:@"56"] || ![total[@"ready"] boolValue] ||
                ![total[@"sponsor"] isEqual:@"billing"] || [total[@"spent"] integerValue]<=0 ||
                [total[@"left"] integerValue]+[total[@"spent"] integerValue]!=5000) break;
            [doc request:@"add" fields:@[@"private",@"draft"]];
            return;
        case 2:
            [doc testPublish:@"total"];
            return;
        case 3:
            if (![total[@"status"] isEqual:@"already"]) break;
            [doc parent:nil];
            return;
        case 4:
            if (![total[@"draft"] isEqual:@"56"] || ![doc.space isEqual:@"sample-prices"]) break;
            for (NSDictionary *row in state[@"rows"]) if ([row[@"key"] isEqual:@"private"]) return;
            [doc request:@"fork" fields:@[@"editor"]];
            return;
        case 5:
            [doc request:@"put" fields:@[@"rate",@"10"]];
            return;
        case 6:
            if (![total[@"status"] isEqual:@"stale"] || [total[@"newFork"] boolValue]) break;
            [doc calculate:nil];
            [doc.window endSheet:doc.window.attachedSheet returnCode:NSAlertFirstButtonReturn];
            return;
        case 7:
            if (![total[@"draft"] isEqual:@"70"] || [total[@"ready"] boolValue]) break;
            puts("PASS AppKit document, stale reason, recompute, publish selected, fork and edit");
            [NSApp terminate:nil];
            return;
    }
    fprintf(stderr,"Document test failed at stage %lu\n",documentStage);
    [NSApp terminate:nil];
}
- (void)receiveDocument:(NSString *)part {
    [documentReply appendString:part];
    if (![documentReply hasSuffix:@">> "]) return;
    NSString *line=[documentReply componentsSeparatedByString:@"\n"].firstObject;
    SpaceWindow *source=documentSource;
    documentSource=nil;
    documentReply=nil;
    replReady=YES;
    NSString *prefix=@"CadetDocument ";
    NSDictionary *state=nil;
    if ([line hasPrefix:prefix]) {
        NSData *data=[[line substringFromIndex:prefix.length] dataUsingEncoding:NSUTF8StringEncoding];
        state=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    }
    if (![state isKindOfClass:NSDictionary.class] || !state[@"name"] || ![state[@"rows"] isKindOfClass:NSArray.class]) {
        NSString *error=[state isKindOfClass:NSDictionary.class]?state[@"error"]:nil;
        [self documentError:error ?: @"Couldn't open this Space. Refresh and try again." from:source];
        return;
    }
    if ([state[@"scene"] isKindOfClass:NSString.class] && scenePeer) {
        NSString *peer=scenePeer;
        scenePeer=nil;
        if (orbitTest && ![state[@"scene"] hasPrefix:
            [NSProcessInfo.processInfo.arguments containsObject:@"--orrery"]?@"2_8_10_8_217_217_":
            [NSProcessInfo.processInfo.arguments containsObject:@"--fourth"]?@"2_8_2_8_3_4_":@"2_8_10_8_3_3_"]) {
            [self finishFarm:NO output:@"Unexpected scene or fork"]; return;
        }
        [self append:[NSString stringWithFormat:@"\nRaytracing :%@ and :%@. Edit the fork with (c.put :%@ :light 6), then render again.\n>> ",
                      state[@"parent"],state[@"name"],state[@"name"]]];
        [self startFarm:peer view:nil scene:state[@"scene"]];
        return;
    }
    if (state[@"message"]) for (SpaceWindow *other in documents.allValues) [other invalidate];
    if (source && !documents[source.space]) return; // closed during the request
    NSString *name=state[@"name"];
    SpaceWindow *doc=documents[name];
    if (!doc) {
        doc=[[SpaceWindow alloc] initWithOwner:self];
        documents[name]=doc;
        [doc.window cascadeTopLeftFromPoint:NSMakePoint(NSMinX(window.frame)+55+22*(documents.count%6),
                                                       NSMaxY(window.frame)-32-22*(documents.count%6))];
    }
    [doc render:state];
    [doc showWindow:nil];
    [doc.window makeKeyAndOrderFront:nil];
    if (smoke && documentSmoke) [self testDocument:doc state:state];
}
- (void)quoteExample:(id)sender {
    [self requestSpace:@[@"example"] from:nil];
}
