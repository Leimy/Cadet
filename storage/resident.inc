// Both private control sockets reuse the same grants, UART barrier and
// retirement receipts. A resumed transaction can have only one recipient.
static void resident_session(word hz) {
    _Static_assert(sizeof(Refuel)==104 && MEMBERS==4,"resident control layout");
    Refuel r;
    while (io(0,&r,sizeof r,0)) {
        word size=0;
        byte payload[1472];
        if (r.slot<residents || r.slot==3) {
            resident_grant(hz,r.slot==3 ? NULL : &r);
        } else {
            net.status=net.attempt=0;
            if (disk_path) {
                if (r.slot==4) {
                    if (r.ms!=1144 || !io(0,payload,1144,0)) break;
                    if (sql_mode) {
                        word lane;
                        memcpy(&lane,payload,sizeof lane);
                        if (lane!=1) die("invalid database endpoint");
                    }
                    if (net.pending) net.status=6;  // collect the earlier operation
                    else {
                        net.pending=1;
                        network_command(hz,0,0,1145,payload,1144);
                    }
                } else if (r.slot!=5) die("bad disk control");
            } else {
                if (r.slot!=4 || r.ms>=4*86400) die("invalid display tick");
                if (!net.pending && net.sample.left[0] && !net.blocked) {
                    net.pending=1;
                    network_command(hz,0,0,9,(byte *)&r.ms,8);
                }
            }
            if (net.pending && !net.status) {
                network_command(hz,0,0,CLIENT_READ,NULL,0);
                if (!net.blocked && net.sample.frames>packets) {
                    if (!transfer(guest_fd,&size,8,0) || !size || size>sizeof payload ||
                        !transfer(guest_fd,payload,(size+7)&~7UL,0)) die("invalid resident reply");
                    packets++;
                    net.pending=0;
                }
            } else if (net.blocked) sample_network(hz,0,0);
        }
        word reply[]={net.status,net.attempt,net.blocked,net.sample.left[0],
                      net.sample.left[1],net.sample.left[2],packets,size,
                      net.pending,net.sample.interrupts};
        if (!io(0,reply,disk_path ? sizeof reply : 8*sizeof(word),1) ||
            (size && !io(0,payload,size,1))) break;
    }
}
