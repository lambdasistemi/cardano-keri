import CardanoKeri.WitnessBoard

/-! The witness identifier is a bijection on keys: the key text is recovered from the
identifier. Support for `CardanoKeri.WitnessBoardGoals`. -/
namespace CardanoKeri.WitnessBoard

theorem hexVal_lt {c : Char} {x : Nat} (h : hexVal c = some x) : x < 16 := by
  unfold hexVal at h
  split at h
  · rename_i hc
    simp at h
    subst h
    have h1 : c.toNat ≤ 57 := hc.2
    omega
  · split at h
    · rename_i hc
      simp at h
      subst h
      have h1 : c.toNat ≤ 102 := hc.2
      have h2 : 97 ≤ c.toNat := hc.1
      omega
    · simp at h

theorem hexVal_digit : ∀ x : Nat, x < 16 → hexVal ("0123456789abcdef".toList.getD x '0') = some x := by decide

theorem hexVal_inj {c c' : Char} {x : Nat} (h : hexVal c = some x) (h' : hexVal c' = some x) : c = c' := by
  have key : ∀ d : Char, hexVal d = some x → d.toNat = (if x < 10 then 48 + x else 87 + x) := by
    intro d hd
    unfold hexVal at hd
    split at hd
    · rename_i hc
      simp at hd
      have h1 : 48 ≤ d.toNat := hc.1
      have h2 : d.toNat ≤ 57 := hc.2
      split <;> omega
    · split at hd
      · rename_i hc
        simp at hd
        have h1 : 97 ≤ d.toNat := hc.1
        have h2 : d.toNat ≤ 102 := hc.2
        split <;> omega
      · simp at hd
  apply Char.ext
  apply UInt32.toNat_inj.mp
  show c.toNat = c'.toNat
  rw [key c h, key c' h']

theorem hexOf_hexBytes : ∀ (l : List Char) (bs : List Nat), hexBytes l = some bs →
    bs.length * 2 = l.length ∧ (∀ b ∈ bs, b < 256) ∧ hexOf bs = String.ofList l
  | [], bs, h => by simp [hexBytes] at h; subst h; simp [hexOf]
  | [_], bs, h => by simp [hexBytes] at h
  | a :: b :: rest, bs, h => by
    simp only [hexBytes, Option.bind_eq_bind, Option.bind_eq_some_iff] at h
    obtain ⟨x, hx, y, hy, r, hr, h⟩ := h
    have hbs : bs = (x * 16 + y) :: r := by simpa using h.symm
    subst hbs
    obtain ⟨l1, l2, l3⟩ := hexOf_hexBytes rest r hr
    have hx16 := hexVal_lt hx
    have hy16 := hexVal_lt hy
    refine ⟨by simp; omega, ?_, ?_⟩
    · intro b hb
      simp at hb
      rcases hb with rfl | hb
      · omega
      · exact l2 b hb
    · have e1 : "0123456789abcdef".toList.getD ((x * 16 + y) / 16) '0' = a := by
        have : (x * 16 + y) / 16 = x := by omega
        rw [this]; exact hexVal_inj (hexVal_digit x hx16) hx
      have e2 : "0123456789abcdef".toList.getD ((x * 16 + y) % 16) '0' = b := by
        have : (x * 16 + y) % 16 = y := by omega
        rw [this]; exact hexVal_inj (hexVal_digit y hy16) hy
      have : hexOf ((x * 16 + y) :: r) = String.ofList ("0123456789abcdef".toList.getD ((x * 16 + y) / 16) '0' ::
          "0123456789abcdef".toList.getD ((x * 16 + y) % 16) '0' :: (hexOf r).toList) := by
        simp [hexOf, List.flatMap_cons]
      rw [this, e1, e2, l3]
      simp

theorem decode_encode : ∀ l : List Nat, (∀ b ∈ l, b < 256) → l.length % 3 = 0 →
    decodeGroups (encodeGroups l) = l
  | [], _, _ => by simp [encodeGroups, decodeGroups]
  | [_], _, h => by simp at h
  | [_, _], _, h => by simp at h
  | x :: y :: z :: rest, hb, hl => by
    have hx := hb x (by simp)
    have hy := hb y (by simp)
    have hz := hb z (by simp)
    have ih := decode_encode rest (fun b h => hb b (by simp [h])) (by simp at hl; omega)
    simp only [encodeGroups, decodeGroups, List.cons_append, List.nil_append, ih]
    have e1 : x / 4 * 4 + ((x % 4) * 16 + y / 16) / 16 = x := by omega
    have e2 : (((x % 4) * 16 + y / 16) % 16) * 16 + ((y % 16) * 4 + z / 64) / 4 = y := by omega
    have e3 : (((y % 16) * 4 + z / 64) % 4) * 64 + z % 64 = z := by omega
    rw [e1, e2, e3]

theorem encode_lt : ∀ l : List Nat, (∀ b ∈ l, b < 256) → ∀ i ∈ encodeGroups l, i < 64
  | [], _ => by simp [encodeGroups]
  | [_], _ => by simp [encodeGroups]
  | [_, _], _ => by simp [encodeGroups]
  | x :: y :: z :: rest, hb => by
    have hx := hb x (by simp)
    have hy := hb y (by simp)
    have hz := hb z (by simp)
    have ih := encode_lt rest (fun b h => hb b (by simp [h]))
    intro i hi
    simp only [encodeGroups, List.cons_append, List.nil_append, List.mem_cons] at hi
    rcases hi with h | h | h | h | h
    all_goals first | omega | exact ih i h

theorem encode_length : ∀ l : List Nat, l.length % 3 = 0 → (encodeGroups l).length = l.length / 3 * 4
  | [], _ => by simp [encodeGroups]
  | [_], h => by simp at h
  | [_, _], h => by simp at h
  | x :: y :: z :: rest, h => by
    have ih := encode_length rest (by simp at h; omega)
    simp only [encodeGroups, List.length_append, List.length_cons, List.length_nil, ih]
    simp at h ⊢
    omega

theorem find_alphabet : ∀ i : Nat, i < 64 →
    b64Alphabet.findIdx? (· == b64Alphabet.getD i 'A') = some i := by decide

theorem mapM_alphabet : ∀ l : List Nat, (∀ i ∈ l, i < 64) →
    (l.map fun i => b64Alphabet.getD i 'A').mapM (fun c => b64Alphabet.findIdx? (· == c)) = some l
  | [], _ => by simp
  | i :: rest, h => by
    have hi := h i (by simp)
    have ih := mapM_alphabet rest (fun j hj => h j (by simp [hj]))
    rw [List.map_cons, List.mapM_cons, find_alphabet i hi]
    simp only [Option.bind_some, ih]
    rfl

theorem witnessId_round_trip (k id : String) (h : witnessId k = some id) : keyOfId id = some k := by
  unfold witnessId at h
  cases hk : keyBytes k with
  | none => simp [hk] at h
  | some bs =>
    simp only [hk, Option.map_some, Option.some.injEq] at h
    subst h
    have hk' := hk
    unfold keyBytes at hk'
    split at hk'
    · rename_i hlen
      obtain ⟨l1, l2, l3⟩ := hexOf_hexBytes k.toList bs hk'
      have hlen' : bs.length = 32 := by simp at l1; omega
      have hk2 : hexOf bs = k := by rw [l3]; exact String.ofList_toList
      have hb : ∀ b ∈ (0 :: bs), b < 256 := by
        intro b hb; simp at hb; rcases hb with rfl | hb; omega; exact l2 b hb
      have hl3 : (0 :: bs).length % 3 = 0 := by simp [hlen']
      have hdec := decode_encode (0 :: bs) hb hl3
      have hlt := encode_lt (0 :: bs) hb
      have hel := encode_length (0 :: bs) hl3
      have hs : ∃ t, encodeGroups (0 :: bs) = 0 :: t := by
        match bs, hlen' with
        | x :: y :: r, _ => exact ⟨(x / 16 :: (x % 16 * 4 + y / 64) :: y % 64 :: encodeGroups r), by simp [encodeGroups]⟩
      obtain ⟨t, ht⟩ := hs
      rw [ht] at hdec hlt hel
      have htl : t.length = 43 := by simp [hlen'] at hel; omega
      unfold keyOfId
      rw [String.toList_ofList]
      simp only [List.length_map, ht, List.tail_cons, htl]
      rw [if_pos trivial, mapM_alphabet t (fun i hi => hlt i (by simp [hi]))]
      simp only []
      rw [hdec]
      simp only [hk2]
    · simp at hk'

end CardanoKeri.WitnessBoard
