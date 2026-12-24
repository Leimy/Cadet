namespace Keel.Carrier

-- The first piece has at most 1200 bytes. Even a maximum Ethernet frame
-- needs just one additional piece. Resident carriers have 32 + 11 bytes
-- of framing and 8 + 20 bytes of UDP/IPv4 headers.
theorem fits (n : Nat) (h : n ≤ 1514) :
    min n 1200 + 71 ≤ 1280 ∧ n - 1200 ≤ 314 ∧ n - 1200 + 71 ≤ 1280 := by
  have small : n - 1200 ≤ 314 := Nat.sub_le_sub_right h 1200
  exact ⟨Nat.le_trans (Nat.add_le_add_right (Nat.min_le_right n 1200) 71) (by decide),
         small, Nat.le_trans (Nat.add_le_add_right small 71) (by decide)⟩

-- After the sequence, length and index checks, concatenate in part order.
theorem reconstruct (frame : List UInt8) :
    frame.take 1200 ++ frame.drop 1200 = frame :=
  List.take_append_drop 1200 frame

#print axioms fits
#print axioms reconstruct
end Keel.Carrier
