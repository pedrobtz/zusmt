// LRAT proofs numbered as the CNF is (#97).
//
// An LRAT checker numbers the CNF's clauses 1..m in file order, and every
// step of the proof names its antecedents by those numbers. CaDiCaL numbers
// clauses from one running counter instead, shared by original and derived
// clauses. Its DIMACS parser reserves the first m ids before anything is
// derived, but clauses added through the API take the next id as they come,
// so an original clause added after a derived one -- after a unit simplified
// an earlier clause, after a solve, a blocking clause from sat_solutions() --
// gets an id that is not its position, and the proof refers to the wrong
// clauses.
//
// So for LRAT CaDiCaL writes to a scratch file, a tracer of our own records
// the id each original clause got, and closing the proof rewrites the
// scratch file into the user's: the k-th original clause becomes k, and a
// derived clause with id d becomes m + d. That keeps derived ids increasing
// and above every original one, which is all LRAT asks. Hints, deletions and
// the binary encoding are mapped the same way.
//
// One more thing the rewrite fixes. When an incremental add brings back a
// clause CaDiCaL had eliminated, it restores it under its old id, which the
// LRAT file had already deleted. Deleting a clause is never needed for a proof
// to check, so deletions of any clause that is later restored are dropped.

#include "vendor/cadical/cadical.hpp"
#include "vendor/cadical/tracer.hpp"
#include "vendor/cadical/ccadical.h"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <new>
#include <vector>

// Appended to ccadical.cpp by tools/patches/cadical.sh.
extern "C" void *zusat_ccadical_solver (CCaDiCaL *ptr);

namespace {

class OriginalIds : public CaDiCaL::Tracer {
public:
  std::vector<int64_t> originals; // CaDiCaL's id for each original clause
  std::vector<int64_t> restored;  // ids of clauses brought back

  void add_original_clause (int64_t id, bool, const std::vector<int> &,
                            bool restore) override {
    if (restore)
      restored.push_back (id);
    else
      originals.push_back (id);
  }
};

class Renumber {
  const std::vector<int64_t> &originals; // increasing: ids only grow
  std::vector<int64_t> restored;         // sorted
  int64_t m;

public:
  Renumber (const OriginalIds &ids)
      : originals (ids.originals), restored (ids.restored),
        m ((int64_t) ids.originals.size ()) {
    std::sort (restored.begin (), restored.end ());
  }

  int64_t map (int64_t id) const {
    int64_t a = id < 0 ? -id : id;
    auto it = std::lower_bound (originals.begin (), originals.end (), a);
    int64_t to = (it != originals.end () && *it == a)
                     ? (int64_t) (it - originals.begin ()) + 1
                     : m + a;
    return id < 0 ? -to : to;
  }

  bool restored_later (int64_t id) const {
    return std::binary_search (restored.begin (), restored.end (), id);
  }
};

/* ------------------------------------------------------------- text */

struct TextIn {
  FILE *f;
  bool bad = false;

  // The next token: 'd', an integer (kind 'n'), or end of file (kind 0).
  int next (int64_t &value) {
    int ch;
    do
      ch = getc (f);
    while (ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t');
    if (ch == EOF)
      return 0;
    if (ch == 'd')
      return 'd';
    bool negative = false;
    if (ch == '-') {
      negative = true;
      ch = getc (f);
    }
    if (ch < '0' || ch > '9') {
      bad = true;
      return 0;
    }
    int64_t x = 0;
    while (ch >= '0' && ch <= '9') {
      x = 10 * x + (ch - '0');
      ch = getc (f);
    }
    if (ch != EOF)
      ungetc (ch, f);
    value = negative ? -x : x;
    return 'n';
  }

  // An integer that must be there.
  bool number (int64_t &value) {
    if (next (value) != 'n') {
      bad = true;
      return false;
    }
    return true;
  }
};

void put_int (FILE *out, int64_t x) {
  char buf[24];
  int n = 0;
  bool negative = x < 0;
  uint64_t u = negative ? (uint64_t) 0 - (uint64_t) x : (uint64_t) x;
  do {
    buf[n++] = (char) ('0' + u % 10);
    u /= 10;
  } while (u);
  if (negative)
    putc ('-', out);
  while (n)
    putc (buf[--n], out);
}

bool renumber_text (const Renumber &r, FILE *in, FILE *out) {
  TextIn t{in};
  std::vector<int64_t> ids;
  int64_t x;
  for (;;) {
    int kind = t.next (x);
    if (kind == 0)
      return !t.bad;
    if (kind != 'n')
      return false;
    int64_t id = x;
    int64_t peek;
    int what = t.next (peek);
    if (what == 'd') {
      ids.clear ();
      for (;;) {
        if (!t.number (x))
          return false;
        if (x == 0)
          break;
        if (!r.restored_later (x))
          ids.push_back (r.map (x));
      }
      if (ids.empty ())
        continue;
      put_int (out, r.map (id));
      fputs (" d", out);
      for (int64_t d : ids)
        putc (' ', out), put_int (out, d);
      fputs (" 0\n", out);
      continue;
    }
    if (what != 'n')
      return false;
    put_int (out, r.map (id));
    // Literals up to the first 0, unchanged; then hints up to the second.
    for (x = peek; x != 0;) {
      putc (' ', out), put_int (out, x);
      if (!t.number (x))
        return false;
    }
    fputs (" 0", out);
    for (;;) {
      if (!t.number (x))
        return false;
      if (x == 0)
        break;
      putc (' ', out), put_int (out, r.map (x));
    }
    fputs (" 0\n", out);
  }
}

/* ----------------------------------------------------------- binary */

// A variable-byte number, 7 bits at a time, least significant first. Returns
// false at end of file or on a number too long to be one.
bool get_varint (FILE *in, uint64_t &x) {
  x = 0;
  for (int shift = 0; shift < 64; shift += 7) {
    int ch = getc (in);
    if (ch == EOF)
      return false;
    x |= (uint64_t) (ch & 0x7f) << shift;
    if (!(ch & 0x80))
      return true;
  }
  return false;
}

void put_varint (FILE *out, uint64_t x) {
  while (x & ~(uint64_t) 0x7f) {
    putc ((int) ((x & 0x7f) | 0x80), out);
    x >>= 7;
  }
  putc ((int) x, out);
}

// Binary LRAT writes an id i as 2|i| + (i < 0), as it does literals.
int64_t decode_id (uint64_t x) {
  int64_t a = (int64_t) (x >> 1);
  return (x & 1) ? -a : a;
}

uint64_t encode_id (int64_t id) {
  uint64_t a = id < 0 ? (uint64_t) 0 - (uint64_t) id : (uint64_t) id;
  return 2 * a + (id < 0);
}

bool renumber_binary (const Renumber &r, FILE *in, FILE *out) {
  std::vector<int64_t> ids;
  uint64_t x;
  for (;;) {
    int kind = getc (in);
    if (kind == EOF)
      return true;
    if (kind == 'd') {
      ids.clear ();
      for (;;) {
        if (!get_varint (in, x))
          return false;
        if (x == 0)
          break;
        int64_t id = decode_id (x);
        if (!r.restored_later (id))
          ids.push_back (r.map (id));
      }
      if (ids.empty ())
        continue;
      putc ('d', out);
      for (int64_t d : ids)
        put_varint (out, encode_id (d));
      putc (0, out);
      continue;
    }
    if (kind != 'a')
      return false;
    if (!get_varint (in, x))
      return false;
    putc ('a', out);
    put_varint (out, encode_id (r.map (decode_id (x))));
    for (;;) { // literals, unchanged
      if (!get_varint (in, x))
        return false;
      put_varint (out, x);
      if (x == 0)
        break;
    }
    for (;;) { // hints
      if (!get_varint (in, x))
        return false;
      if (x == 0)
        break;
      put_varint (out, encode_id (r.map (decode_id (x))));
    }
    putc (0, out);
  }
}

} // namespace

// Connects a recorder of original clause ids to the solver, which must still
// be configuring. Returns it, or NULL if it could not be allocated.
extern "C" void *zusat_ids_connect (CCaDiCaL *wrapper) {
  CaDiCaL::Solver *solver =
      (CaDiCaL::Solver *) zusat_ccadical_solver (wrapper);
  OriginalIds *ids = new (std::nothrow) OriginalIds ();
  if (ids)
    solver->connect_proof_tracer (ids, false);
  return ids;
}

// Disconnects the recorder and frees it. CaDiCaL frees the tracers still
// connected when the solver is released, so this must come before that or
// not at all.
extern "C" void zusat_ids_disconnect (CCaDiCaL *wrapper, void *ids) {
  CaDiCaL::Solver *solver =
      (CaDiCaL::Solver *) zusat_ccadical_solver (wrapper);
  OriginalIds *p = (OriginalIds *) ids;
  solver->disconnect_proof_tracer (p);
  delete p;
}

// Rewrites CaDiCaL's LRAT in `raw`, from its start, into `out`. Returns 1 on
// success and 0 if `raw` is not LRAT as CaDiCaL writes it, or on a read or
// write error. Throws nothing and calls nothing of R's, so a finalizer can
// use it.
extern "C" int zusat_lrat_renumber (void *ids, FILE *raw, FILE *out,
                                    int binary) {
  try {
    Renumber r (*(OriginalIds *) ids);
    if (fflush (raw) != 0 || fseek (raw, 0, SEEK_SET) != 0)
      return 0;
    bool ok = binary ? renumber_binary (r, raw, out)
                     : renumber_text (r, raw, out);
    if (ferror (raw) || ferror (out))
      ok = false;
    return ok;
  } catch (...) {
    return 0;
  }
}
