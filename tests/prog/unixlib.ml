(* the Unix library over APE: files, directories, pipes, fork, wait, time *)
let () =
  let f = Filename.concat (Filename.get_temp_dir_name ()) "ocamltest.txt" in
  let oc = open_out f in output_string oc "line one\nline two\n"; close_out oc;
  let ic = open_in f in
  let l1 = input_line ic in let l2 = input_line ic in close_in ic;
  assert (l1 = "line one" && l2 = "line two");
  let st = Unix.stat f in assert (st.Unix.st_size = 18);
  Unix.unlink f;
  let d = Unix.opendir "/" in
  let rec count n = match Unix.readdir d with _ -> count (n + 1) | exception End_of_file -> n in
  let n = count 0 in Unix.closedir d; assert (n > 2);
  let r, w = Unix.pipe () in
  (match Unix.fork () with
   | 0 -> ignore (Unix.write_substring w "from child" 0 10); Unix._exit 7
   | pid ->
     let b = Bytes.create 10 in
     let k = Unix.read r b 0 10 in
     assert (Bytes.sub_string b 0 k = "from child");
     (match Unix.waitpid [] pid with
      | _, Unix.WEXITED 7 -> ()
      | _ -> failwith "child status"));
  assert (Unix.gettimeofday () > 1.7e9);
  Printf.printf "cwd %s\n" (Sys.getcwd ());
  print_endline "ok unixlib"
