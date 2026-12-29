with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
function Entropy return Word with SPARK_Mode, Export, Convention => C,
  Global => (In_Out => Environment), External_Name => "guest_entropy",
  Side_Effects, Post => Entropy'Result in 0 .. 1;
