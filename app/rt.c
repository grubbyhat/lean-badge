// The part of Lean's runtime this app needs, written for the badge: one
// thread, plain malloc, 32-bit. It follows the layouts and ownership rules in
// Lean's own lean/lean.h. Whole numbers of 2^31 and up are not supported and
// stop the app with a message; they never give a wrong answer.
#include <lean/lean.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static size_t live; // objects allocated and not yet freed
size_t rt_live_objects(void) { return live; }

// --- stopping ----------------------------------------------------------------
LEAN_NORETURN static void stop(const char *why)
{
    printf("lean: stopped: %s\n", why);
    fflush(stdout);
    __builtin_trap();
}
void lean_internal_panic(char const *msg) { stop(msg); }
void lean_internal_panic_out_of_memory(void) { stop("out of memory"); }
void lean_internal_panic_unreachable(void) { stop("unreachable code"); }
void lean_internal_panic_rc_overflow(void) { stop("reference count overflow"); }
void lean_internal_panic_overflow(void) { stop("size overflow"); }
lean_object *lean_panic_fn(lean_object *def, lean_object *msg) { (void)def; stop(lean_string_cstr(msg)); }
lean_object *lean_panic_fn_borrowed(lean_object *def, lean_object *msg) { (void)def; stop(lean_string_cstr(msg)); }
lean_object *lean_array_get_panic(lean_object *def) { (void)def; stop("array index out of range"); }
lean_object *lean_array_set_panic(lean_object *a, lean_object *v) { (void)a; (void)v; stop("array index out of range"); }

// --- memory --------------------------------------------------------------------
// lean.h puts a size word before each small object; every object here has one.
void lean_inc_heartbeat(void) { live++; } // lean.h calls it once per small object
void free_sized(void *p, size_t sz)
{
    (void)sz;
    live--;
    free(p);
}
lean_object *lean_alloc_object(size_t sz)
{
    size_t *p = sz < SIZE_MAX - sizeof(size_t) ? malloc(sizeof(size_t) + sz) : NULL;
    if (!p) lean_internal_panic_out_of_memory();
    live++;
    *p = sz;
    return (lean_object *)(p + 1);
}
void lean_free_object(lean_object *o) { lean_free_small_object(o); }

// Drops one reference; an object that has none left joins the list `todo`,
// linked through its count (a pointer fits in it on a 32-bit chip).
_Static_assert(sizeof(void *) == sizeof(int), "32-bit only");
static void drop(lean_object *o, lean_object **todo)
{
    if (!o || lean_is_scalar(o)) return;
    if (o->m_rc > 1) {
        o->m_rc--;
    } else if (o->m_rc == 1) {
        o->m_rc = (int)(size_t)*todo;
        *todo = o;
    }
}

void lean_dec_ref_cold(lean_object *o)
{
    if (o->m_rc != 1) return; // lives for ever
    lean_object *todo = NULL;
    drop(o, &todo);
    while (todo) {
        o = todo;
        todo = (lean_object *)(size_t)(unsigned)o->m_rc;
        uint8_t tag = lean_ptr_tag(o);
        if (tag <= LeanMaxCtorTag) {
            unsigned n = lean_ctor_num_objs(o);
            for (unsigned i = 0; i < n; i++) drop(lean_ctor_obj_cptr(o)[i], &todo);
        } else if (tag == LeanClosure) {
            unsigned n = lean_closure_num_fixed(o);
            for (unsigned i = 0; i < n; i++) drop(lean_closure_arg_cptr(o)[i], &todo);
        } else if (tag == LeanArray) {
            size_t n = lean_array_size(o);
            for (size_t i = 0; i < n; i++) drop(lean_array_cptr(o)[i], &todo);
        } else if (tag == LeanThunk) {
            drop(lean_to_thunk(o)->m_value, &todo);
            drop(lean_to_thunk(o)->m_closure, &todo);
        } else if (tag == LeanRef) {
            drop(lean_to_ref(o)->m_value, &todo);
        } else if (tag != LeanScalarArray && tag != LeanString) {
            stop("cannot free this kind of object");
        }
        lean_free_small_object(o);
    }
}

void lean_mark_persistent(lean_object *o)
{
    if (!o || lean_is_scalar(o) || o->m_rc == 0) return;
    o->m_rc = 0;
    uint8_t tag = lean_ptr_tag(o);
    if (tag <= LeanMaxCtorTag) {
        for (unsigned i = 0; i < lean_ctor_num_objs(o); i++) lean_mark_persistent(lean_ctor_obj_cptr(o)[i]);
    } else if (tag == LeanClosure) {
        for (unsigned i = 0; i < lean_closure_num_fixed(o); i++) lean_mark_persistent(lean_closure_arg_cptr(o)[i]);
    } else if (tag == LeanArray) {
        for (size_t i = 0; i < lean_array_size(o); i++) lean_mark_persistent(lean_array_cptr(o)[i]);
    } else if (tag != LeanScalarArray && tag != LeanString) {
        stop("cannot keep this kind of object");
    }
}
void lean_mark_mt(lean_object *o) { (void)o; } // one thread
void lean_inc_ref_huge_n(lean_object *o, size_t n) { (void)o; (void)n; lean_internal_panic_rc_overflow(); }

lean_object *lean_obj_once_cold(lean_object **loc, lean_once_cell_t *tok, lean_object *(*init)(void))
{
    lean_object *v = init();
    lean_mark_persistent(v);
    *loc = v;
    tok->state = 1;
    return v;
}
#define ONCE(T, name) \
    T name(T *loc, lean_once_cell_t *tok, T (*init)(void)) { *loc = init(); tok->state = 1; return *loc; }
ONCE(uint8_t, lean_uint8_once_cold)
ONCE(uint16_t, lean_uint16_once_cold)
ONCE(uint32_t, lean_uint32_once_cold)
ONCE(uint64_t, lean_uint64_once_cold)
ONCE(size_t, lean_usize_once_cold)

// --- arrays ----------------------------------------------------------------------
lean_object *lean_copy_expand_array(lean_object *a, bool expand)
{
    size_t n = lean_array_size(a), cap = lean_array_capacity(a);
    if (expand) {
        if (cap > SIZE_MAX / 16) lean_internal_panic_overflow();
        cap = (cap + 1) * 2;
    }
    lean_object *r = lean_alloc_array(n, cap);
    memcpy(lean_array_cptr(r), lean_array_cptr(a), n * sizeof(lean_object *));
    if (lean_is_exclusive(a)) {
        lean_free_object(a); // its elements moved
    } else {
        for (size_t i = 0; i < n; i++) lean_inc(lean_array_cptr(r)[i]);
        lean_dec(a);
    }
    return r;
}
lean_object *lean_copy_expand_array_nonlinear(lean_object *a, bool expand) { return lean_copy_expand_array(a, expand); }

lean_object *lean_array_push(lean_object *a, lean_object *v)
{
    size_t n = lean_array_size(a), cap = lean_array_capacity(a);
    if (!lean_is_exclusive(a)) a = lean_copy_expand_array(a, cap < 2 * n + 1);
    else if (n == cap) a = lean_copy_expand_array(a, true);
    lean_array_cptr(a)[n] = v;
    lean_array_set_size(a, n + 1);
    return a;
}

lean_object *lean_copy_sarray(lean_object *a, size_t cap)
{
    unsigned esz = lean_sarray_elem_size(a);
    size_t n = lean_sarray_size(a);
    if (cap < n) cap = n;
    lean_object *r = lean_alloc_sarray(esz, n, cap);
    memcpy(lean_to_sarray(r)->m_data, lean_to_sarray(a)->m_data, n * esz);
    lean_dec(a);
    return r;
}
lean_object *lean_copy_sarray_nonlinear(lean_object *a, size_t cap) { return lean_copy_sarray(a, cap); }

lean_object *lean_byte_array_push(lean_object *a, uint8_t b)
{
    size_t n = lean_sarray_size(a);
    if (!lean_is_exclusive(a) || n == lean_sarray_capacity(a)) {
        if (n > SIZE_MAX / 4) lean_internal_panic_overflow();
        a = lean_copy_sarray(a, (n + 1) * 2);
    }
    lean_to_sarray(a)->m_data[n] = b;
    lean_sarray_set_size(a, n + 1);
    return a;
}

lean_object *lean_mk_array(lean_object *n, lean_object *v)
{
    if (!lean_is_scalar(n)) lean_internal_panic_out_of_memory();
    size_t sz = lean_unbox(n);
    lean_object *r = lean_alloc_array(sz, sz);
    for (size_t i = 0; i < sz; i++) {
        lean_inc(v);
        lean_array_cptr(r)[i] = v;
    }
    lean_dec(v);
    return r;
}

static size_t to_size(lean_object *n)
{
    if (!lean_is_scalar(n)) lean_internal_panic_overflow();
    return lean_unbox(n);
}
// Writes len bytes of src (borrowed) from src_off over dest at dest_off, growing dest.
lean_object *lean_byte_array_copy_slice(lean_object *src, lean_object *o_src_off, lean_object *dest,
                                        lean_object *o_dest_off, lean_object *o_len, uint8_t exact)
{
    size_t ssz = lean_sarray_size(src), dsz = lean_sarray_size(dest);
    size_t src_off = to_size(o_src_off), dest_off = to_size(o_dest_off), len = to_size(o_len);
    if (src_off > ssz) return dest;
    if (len > ssz - src_off) len = ssz - src_off;
    if (dest_off > dsz) dest_off = dsz;
    size_t size = dest_off + len > dsz ? dest_off + len : dsz;
    if (!lean_is_exclusive(dest) || lean_sarray_capacity(dest) < size) {
        dest = lean_copy_sarray(dest, exact ? size : 2 * size);
    }
    lean_sarray_set_size(dest, size);
    memcpy(lean_to_sarray(dest)->m_data + dest_off, lean_to_sarray(src)->m_data + src_off, len);
    return dest;
}

// --- text --------------------------------------------------------------------------
static lean_object *text(const char *s, size_t bytes, size_t chars, size_t cap)
{
    lean_object *r = lean_alloc_string(bytes + 1, cap < bytes + 1 ? bytes + 1 : cap, chars);
    memcpy(lean_to_string(r)->m_data, s, bytes);
    lean_to_string(r)->m_data[bytes] = 0;
    return r;
}
static size_t count_chars(const char *s, size_t bytes)
{
    size_t n = 0;
    for (size_t i = 0; i < bytes; i++) n += ((unsigned char)s[i] & 0xc0) != 0x80;
    return n;
}
lean_object *lean_mk_string_unchecked(char const *s, size_t sz, size_t len) { return text(s, sz, len, 0); }
lean_object *lean_mk_string_from_bytes_unchecked(char const *s, size_t sz) { return text(s, sz, count_chars(s, sz), 0); }
lean_object *lean_mk_ascii_string_unchecked(char const *s) { return text(s, strlen(s), strlen(s), 0); }
lean_object *lean_mk_string(char const *s) { return lean_mk_string_from_bytes_unchecked(s, strlen(s)); }

lean_object *lean_copy_string(lean_object *s, size_t cap)
{
    lean_object *r = text(lean_string_cstr(s), lean_string_size(s) - 1, lean_string_len(s), cap);
    lean_dec(s);
    return r;
}
lean_object *lean_copy_string_nonlinear(lean_object *s, size_t cap) { return lean_copy_string(s, cap); }

lean_object *lean_string_push_cold(lean_object *s, uint32_t c)
{
    // lean.h pushes in place when the string is ours and has 4 bytes spare.
    return lean_string_push(lean_copy_string(s, 2 * (lean_string_size(s) + 4)), c);
}

lean_object *lean_string_append(lean_object *a, lean_object *b)
{
    size_t na = lean_string_size(a) - 1, nb = lean_string_size(b) - 1, chars = lean_string_len(b);
    if (nb == 0) return a;
    if (!lean_is_exclusive(a) || lean_string_capacity(a) < na + nb + 1) {
        lean_inc(b); // a and b may be the same string
        a = lean_copy_string(a, 2 * (na + nb + 1));
        memcpy(lean_to_string(a)->m_data + na, lean_string_cstr(b), nb);
        lean_dec(b);
    } else {
        memcpy(lean_to_string(a)->m_data + na, lean_string_cstr(b), nb);
    }
    lean_to_string(a)->m_data[na + nb] = 0;
    lean_to_string(a)->m_size = na + nb + 1;
    lean_to_string(a)->m_length += chars;
    return a;
}

bool lean_string_eq_cold(lean_object *a, lean_object *b)
{
    return memcmp(lean_string_cstr(a), lean_string_cstr(b), lean_string_size(a)) == 0;
}

lean_object *lean_string_to_utf8(lean_object *s)
{
    size_t n = lean_string_size(s) - 1;
    lean_object *r = lean_alloc_sarray(1, n, n);
    memcpy(lean_to_sarray(r)->m_data, lean_string_cstr(s), n);
    lean_dec(s); // the string is ours to release
    return r;
}

// --- whole numbers of 2^31 and up: refused --------------------------------------------
#define BIG stop("a whole number passed 2^31")
#define BIG2(name) lean_object *name(lean_object *a, lean_object *b) { (void)a; (void)b; BIG; }
#define BIGCMP(name) bool name(lean_object *a, lean_object *b) { (void)a; (void)b; BIG; }
BIG2(lean_nat_big_add) BIG2(lean_nat_big_sub) BIG2(lean_nat_big_mul) BIG2(lean_nat_big_div)
BIG2(lean_nat_big_mod) BIG2(lean_nat_big_land) BIG2(lean_nat_big_lor) BIG2(lean_nat_big_xor)
BIG2(lean_nat_big_div_exact) BIG2(lean_nat_big_shiftr)
BIGCMP(lean_nat_big_eq) BIGCMP(lean_nat_big_le) BIGCMP(lean_nat_big_lt)
lean_object *lean_nat_big_succ(lean_object *a) { (void)a; BIG; }
lean_object *lean_nat_overflow_mul(size_t a, size_t b) { (void)a; (void)b; BIG; }
lean_object *lean_big_usize_to_nat(size_t n) { (void)n; BIG; }
lean_object *lean_big_uint64_to_nat(uint64_t n) { (void)n; BIG; }
lean_object *lean_cstr_to_nat(char const *n) { (void)n; BIG; }
uint8_t lean_uint8_of_big_nat(lean_object *a) { (void)a; BIG; }
uint32_t lean_uint32_of_big_nat(lean_object *a) { (void)a; BIG; }
uint64_t lean_uint64_of_big_nat(lean_object *a) { (void)a; BIG; }
bool lean_sarray_eq_cold(lean_object *a, lean_object *b) // same size already
{
    return memcmp(lean_sarray_cptr(a), lean_sarray_cptr(b), lean_sarray_size(a)) == 0;
}

size_t lean_usize_of_big_nat(lean_object *a) { (void)a; BIG; }

// --- starting ----------------------------------------------------------------------------
// All the app uses from Lean's library that needs setting up is the empty byte array.
lean_object *l_ByteArray_empty;
void lean_initialize_runtime_module(void) {}
lean_object *initialize_Init(uint8_t builtin) {
    (void)builtin;
    if (!l_ByteArray_empty) {
        l_ByteArray_empty = lean_alloc_sarray(1, 0, 0);
        lean_mark_persistent(l_ByteArray_empty);
    }
    return lean_io_result_mk_ok(lean_box(0));
}

// Lean's own internal checks: on in the checked build, compiled out otherwise.
void lean_notify_assert(const char *file, int line, const char *what)
{
    printf("lean: check failed at %s:%d: %s\n", file, line, what);
    stop("a check failed");
}
