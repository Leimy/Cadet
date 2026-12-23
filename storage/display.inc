// Private display control socket. Reuse the resident grant, serial barrier
// and final settlement paths. A stopped producer never holds up a frame.
static void display_session(word hz) {
    _Static_assert(sizeof(Refuel)==104 && MEMBERS==4,"display control layout");
    Refuel r;
    while (io(0,&r,sizeof r,0)) {
        word size=0;
        byte payload[1472];
        if (r.slot<=residents) {
            resident_grant(hz,r.slot==residents ? NULL : &r);
        } else {
            if (r.slot!=residents+1 || r.ms>=4*86400) die("invalid display tick");
            net.status=net.attempt=0;
            // At most one incomplete publication. A preempted display
            // resumes it on renewal before accepting another command.
            if (!net.pending && net.sample.left[0] && !net.blocked) {
                net.pending=1;
                network_command(hz,0,0,9,(byte *)&r.ms,8);
            }
            if (net.pending) {
                network_command(hz,0,0,CLIENT_READ,NULL,0);
                if (!net.blocked && net.sample.frames>packets) {
                    if (!transfer(guest_fd,&size,8,0) || !size || size>sizeof payload ||
                        !transfer(guest_fd,payload,(size+7)&~7UL,0)) die("invalid display list");
                    packets++;
                    net.pending=0;
                }
            } else if (net.blocked) sample_network(hz,0,0);
        }
        word reply[]={net.status,net.attempt,net.blocked,net.sample.left[0],
                      net.sample.left[1],net.sample.left[2],packets,size};
        if (!io(0,reply,sizeof reply,1) || (size && !io(0,payload,size,1))) break;
    }
}
