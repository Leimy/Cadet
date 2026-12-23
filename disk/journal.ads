with Channels; use Channels;
package Journal with SPARK_Mode is
   -- Only the service has the channel to the raw block device.
   procedure Recover (Ticket : in out Word; P : out Page; Result : out Word)
     with Global => (In_Out => Bus);
   procedure Commit (Ticket : in out Word; P : Page; Result : out Word)
     with Global => (In_Out => Bus);
end Journal;
