--  Apple board grant, shared by page construction and the EL0 driver.
--  These are guest addresses. Device protocols belong to user space.
package Console_Window with Pure, SPARK_Mode is
   Base     : constant := 16#400D_0000#;
   Pool     : constant := Base + 4 * 4096;
   Physical : constant := 16#7042_0000#;
   Bytes    : constant := 8 * 4096;
   Limit    : constant := Pool + Bytes;
end Console_Window;
