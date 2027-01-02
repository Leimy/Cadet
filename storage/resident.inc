#include "desktop-net.inc"

// Both private control sockets reuse the same grants, UART barrier and
// retirement receipts. A resumed transaction can have only one recipient.
static void resident_session(word hz) {
    _Static_assert(sizeof(Refuel)==104 && MEMBERS==4,"resident control layout");
    // The display profile uses slot 3 for a client. Its control port
    // follows the frame, retire, install and inspect commands.
    const word control=display_mode ? 8 : 3;
    Refuel r;
    while (io(0,&r,sizeof r,0)) {
        word size=0;
        byte payload[DISPLAY_PAYLOAD];
        word expected[MEMBERS]={0};
        word grant[2]={DIRECT,1}; // operation, epoch captured at the sender
        GrantReply receipt={0};
        if (display_mode && (!io(0,expected+1,3*sizeof(word),0) ||
                             !io(0,grant,sizeof grant,0))) break;
#ifdef CADET_VZ
        if (display_mode && r.slot==20) {
            word header[5]={0x4341444554524550ULL,r.ms}, n;
            byte data[4080]={0};
            if (getenv("CADET_WARM_IMAGE") || r.ms>2048 || (r.ms && !io(0,data,r.ms,0)) ||
                !transfer(guest_fd,header,sizeof header,1) ||
                (r.ms && !transfer(guest_fd,data,(r.ms+7)&~7UL,1)) ||
                !transfer(guest_fd,&n,sizeof n,0) || n>sizeof data ||
                (n && !transfer(guest_fd,data,(n+7)&~7UL,0)) ||
                !io(0,&n,sizeof n,1) || (n && !io(0,data,n,1)))
                die("desktop prompt unavailable");
            continue;
        }
        if (display_mode && r.slot==19 && getenv("CADET_WARM_IMAGE") && !paired) {
            if (r.ms<232 || r.ms>65536 || grant[0]!=boot_id) die("invalid replacement");
            replacement[1]=0x4b45454c;
            replacement[2]=expected[1];
            replacement[3]=expected[2];
            replacement[4]=r.ms;
            return;
        }
        if (display_mode && r.slot==18) {
            word header[5]={0x434144455456534bULL,r.ms}, reply[3];
            if (!transfer(guest_fd,header,sizeof header,1) ||
                !transfer(guest_fd,reply,sizeof reply,0) || !io(0,reply,sizeof reply,1))
                die("desktop transport unavailable");
            continue;
        }
#endif
        if (display_mode && r.slot==17) {
            word header[5]={0x4341444554564f4cULL,r.ms}, reply[3];
            byte data[4048]={0};
            if (r.ms<80 || r.ms>sizeof data || !io(0,data,r.ms,0) ||
                !transfer(guest_fd,header,sizeof header,1) ||
                !transfer(guest_fd,data,(r.ms+7)&~7UL,1) ||
                !transfer(guest_fd,reply,sizeof reply,0) || reply[2]>3968 ||
                !transfer(guest_fd,data,(reply[2]+7)&~7UL,0) ||
                !io(0,reply,sizeof reply,1) || !io(0,data,reply[2],1))
                die("desktop Space service unavailable");
            continue;
        }
        if (display_mode && r.slot==16) {
            DeskRequest q={.op=grant[0],.epoch=grant[1],.ms=r.ms,.target=expected[1]};
            DeskReply answer={0};
            if (q.op<D_FUND || (q.op>D_FORGET && q.op!=D_STATS)) die("invalid desktop account command");
            memcpy(q.sponsor,r.sponsor,41);
            memcpy(q.ref,r.ref,41);
            if (!io(0,q.actor,41,0)) break;
            desktop_book(&q,&answer);
            if (q.op==D_STATS)
                snprintf(answer.text,sizeof answer.text,"%llu %llu %llu",answer.status,answer.id,answer.epoch);
            if (!io(0,answer.text,sizeof answer.text,1)) break;
            continue;
        }
        if (display_mode && r.slot>=9) {
            group=&uplink;
            int ok=desktop_network(hz,r,grant[0],grant[1]);
            group=&primary;
            if (!ok) break;
            continue;
        }
        word view=display_mode ? (r.slot==5 || r.slot==6 ? r.ms : r.slot<residents ? r.slot : 0) : 0;
        if (display_mode && (view>=residents || ((r.slot==5 || r.slot==6) && !view)))
            die("invalid display client");
        // Drain the routing snapshot even for a stale channel generation.
        char routes[4][48]={{0}};
        int fresh=0;
        if (display_mode && r.slot==6) {
            if (!io(0,&routes[1],3*sizeof routes[0],0)) break;
            memset(&selection,0,sizeof selection);
        }
        if (display_mode && grant[0]!=DIRECT && grant[0]!=GIVE) {
            if (r.slot!=control) die("invalid grant control");
            desktop_grant(&r,grant[0],grant[1],&receipt);
        } else if (view && expected[view]!=view_generation[view]) {
            group->report.status=8; // delayed control for an earlier execution
            group->report.attempt=0;
        } else if (display_mode && r.slot==6) {
            if (!r.sponsor[0] || r.sponsor[40] || r.ref[1] || (r.ref[0]!='0' && r.ref[0]!='1'))
                die("invalid display installation");
            fresh=r.ref[0]=='1';
            strcpy(routes[0],r.sponsor);
            group->report.attempt=0;
            if (view_loaded(view) && !retired_view[view][0]) group->report.status=STILL_FUNDED;
            else if (!view_loaded(view) && !fresh) group->report.status=6;
            else if (!group->report.sample.left[0] || group->report.pending || group->report.blocked ||
                     view_generation[view]==UINT32_MAX) group->report.status=9;
            else {
                network_command(hz,fresh,view_id(view),DISPLAY_SPACE,(byte *)routes,sizeof routes);
                if (group->report.status==7 && fresh) {
                    from_space[view]=1;
                    strcpy(view_name[view],r.sponsor);
                    group->names[view]=view_name[view];
                }
            }
        } else if (view && (r.slot==5 || retired_view[view][0] || !view_loaded(view))) {
            if (view_loaded(view) && !retired_view[view][0]) network_command(hz,0,view_id(view),DISPLAY_RETIRE,NULL,0);
            group->report.status=6;
            group->report.attempt=group->report.grants[view].id;
        } else if (view && view_generation[view] && (!group->report.sample.left[0] || group->report.blocked)) {
            group->report.status=9;
            group->report.attempt=0;
        } else if (sql_mode && (r.slot<2 || r.slot==BOOK_DEPOSIT || r.slot==BOOK_BALANCE || r.slot==BOOK_KILL ||
                               r.slot==BOOK_ACCOUNTS || book_suffix(r.slot))) {
            memcpy(payload,&r,sizeof r);
            unsigned suffix=book_suffix(r.slot);
            if (suffix && !io(0,payload+sizeof r,suffix,0)) break;
            network_command(hz,0,0,BOOK_CONTROL,payload,sizeof r+suffix);
            if (r.slot==BOOK_KILL) {
                // A pending command can no longer be collected. An
                // in-flight device completion may still reach the hub.
                sql_retired=1;
                group->report.pending=0;
            }
        } else if (sql_retired && (r.slot==4 || r.slot==5)) {
            if (r.slot==4 && (r.ms!=1144 || !io(0,payload,1144,0))) break;
            group->report.status=B_RETIRED;
            group->report.attempt=0;
        } else if (sql_mode && r.slot==2) die("reserved machine slot");
        else if (r.slot<residents || r.slot==control) {
            resident_grant(hz,r.slot==control ? NULL : &r,grant[0],grant[1],&receipt);
        } else {
            group->report.status=group->report.attempt=0;
            if (disk_path) {
                if (r.slot==4) {
                    if (r.ms!=1144 || !io(0,payload,1144,0)) break;
                    if (sql_mode) {
                        word lane;
                        memcpy(&lane,payload,sizeof lane);
                        if (lane!=1) die("invalid database endpoint");
                    }
                    if (group->report.pending) group->report.status=6;  // collect the earlier operation
                    else {
                        group->report.pending=1;
                        network_command(hz,0,0,1145,payload,1144);
                    }
                } else if (r.slot!=5) die("bad disk control");
            } else {
                word tick[7]={r.ms,expected[1],expected[2],expected[3]};
                size_t length=4*sizeof(word);
                if (r.slot==7) {
                    if (!io(0,tick+4,3*sizeof(word),0)) break;
                    if ((r.ms&0xfffff)>=86400 || tick[4]<1 || tick[4]>5) die("invalid inspection");
                    length=sizeof tick;
                } else if (r.slot!=4 || (r.ms&0xfffff)>=8*86400) die("invalid display tick");
                if (!group->report.pending && group->report.sample.left[0] && !group->report.blocked) {
                    group->report.pending=1;
                    // Carry the original destinations all the way to the compositor.
                    network_command(hz,0,0,1+length,(byte *)tick,length);
                }
            }
            if (group->report.pending && !group->report.status) {
                network_command(hz,0,0,CLIENT_READ,NULL,0);
                if (!group->report.blocked && group->report.sample.frames>group->packets) {
                    if (!transfer(guest_fd,&size,8,0) || !size || size>sizeof payload ||
                        !transfer(guest_fd,payload,(size+7)&~7UL,0)) die("invalid resident reply");
                    group->packets++;
                    group->report.pending=0;
                }
            } else if (group->report.blocked) sample_network(hz,0,0);
        }
        word flags=group->report.blocked;
        if (display_mode) {
            for (unsigned i=1;i<residents;i++)
                if (!view_loaded(i) || retired_view[i][0]) flags|=1UL<<i;
        }
        word reply[]={group->report.status,group->report.attempt,flags,group->report.sample.left[0],
                      group->report.sample.left[1],group->report.sample.left[2],group->packets,size,
                      group->report.pending,group->report.sample.interrupts};
        // The query front end occupies guest slot 3. The application
        // console keeps driver and SQLite in its usual first two columns.
        word extra[]={group->report.sample.left[0],group->report.sample.left[2],account_reply.funded,
                      account_reply.held,account_reply.spent,account_reply.available};
        if (sql_mode) reply[3]=group->report.sample.left[3];
        if (!io(0,reply,disk_path ? sizeof reply : 8*sizeof(word),1) ||
            (display_mode && (!io(0,group->report.sample.left+3,sizeof(word),1) ||
                              !io(0,view_generation+1,3*sizeof(word),1) ||
                              !io(0,&receipt,sizeof receipt,1) ||
                              (r.slot==6 && !io(0,&selection,sizeof selection,1)))) ||
            (sql_mode && !io(0,extra,sizeof extra,1)) ||
            (sql_mode && r.slot==BOOK_ACCOUNTS && !io(0,&account_reply.accounts,sizeof(AccountPage),1)) ||
            (sql_mode && loan_command(r.slot) && !io(0,&account_reply.loan,sizeof(Loan),1)) ||
            (sql_mode && grant_command(r.slot) && !io(0,&account_reply.grant,sizeof(GrantMessage),1)) ||
            (size && !io(0,payload,size,1))) break;
    }
}
