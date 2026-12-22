(* The result type of the parser test: ocamlyacc's generated interface refers
   to it qualified (Exprs.expr) — the way the compiler's own parser.mly refers
   to Parsetree types — so the generated .mli resolves it from the search
   path; the header of arith.mly opens it for the actions. tests/gens.sh
   compiles it with the installed ocamlyacc output. *)
type expr = N of int | Add of expr * expr
