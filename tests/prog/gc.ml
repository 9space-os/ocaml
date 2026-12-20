(* the minor and major heaps (OCaml's reservation: mmap PROT_NONE, then
   mprotect, APE's segprot), compaction, finalisers, weak tables *)
let () =
  let l = ref [] in
  for i = 1 to 2_000_000 do
    l := (i, string_of_int i) :: !l;
    if i mod 100_000 = 0 then l := List.filteri (fun j _ -> j < 1000) !l
  done;
  let big = Array.init 200 (fun i -> Bytes.make (1 lsl 16) (Char.chr (i land 255))) in
  Gc.full_major ();
  Gc.compact ();
  let finalised = ref 0 in
  for _ = 1 to 1000 do
    let r = ref 0 in
    Gc.finalise (fun _ -> incr finalised) r
  done;
  Gc.full_major ();
  let st = Gc.quick_stat () in
  assert (Bytes.get big.(7) 0 = '\007');
  Printf.printf "minor %d major %d compactions %d finalised %d\n"
    st.Gc.minor_collections st.Gc.major_collections st.Gc.compactions !finalised;
  assert (!finalised > 0);
  print_endline "ok gc"
