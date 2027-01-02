with Channels; use Channels;
package Journal with SPARK_Mode is
   -- Each area owns 32 sectors. Keep the original selector at LBA 0.
   type Area is (Primary, Environment);
   -- Only the service has the channel to the raw block device.
   procedure Recover (Ticket : in out Word; P : out Page; Result : out Word;
                     Part : Area := Primary)
     with Global => (In_Out => Bus);
   procedure Commit (Ticket : in out Word; P : Page; Result : out Word;
                     Part : Area := Primary)
     with Global => (In_Out => Bus);
end Journal;
