# Gaps found in kama, from building @kama/nats

Written **for the kama project**. Each entry is the smallest program that shows it, **run** on the version named. This file is
not part of the published package.

**Compiler:** `kama 0.9.1331`, which CI pins and the manifests' floor names. Each was run again on 0.9.1392 on 2026-12-29: KNA-5 is
fixed there, KNA-3 has a better way round, and the others are as they were. We are not attached to any workaround: if a fix
changes the right design here, say so.

**Priorities:** HIGH, wrong or dangerous today; MED, a missing capability whose workaround costs something; LOW, ergonomics.

## OPEN

### KNA-1 · MED · `JsonValue` is not `Sendable`

```kama
import { std::serialization::text::json::JsonValue };
export { Holder };
type resource Holder implements Sendable { JsonValue value; public ctor make(JsonValue value) { this.value = give value; } }
```

> `Holder` declares `implements Sendable`, but its field `value` (of type `…::JsonValue`) is not Sendable

A type that keeps a parsed document cannot go to another isolate, though the document owns all it holds: strings, numbers,
lists and maps of itself.

**Workaround:** `Fields` (`src/wire/fields.kama`) keeps each member as its JSON text, and parses it again at every read.

### KNA-4 · MED · `Sha256` is not `Sendable`

```kama
import { std::digest::sha256::Sha256 };
type resource Holder implements Sendable { Sha256 hash; public ctor make() { this.hash = Sha256.make(); } }
fn uint8 main() { Holder h = Holder.make(); return 0ui8; }
```

> `Holder` declares `implements Sendable`, but its field `hash` (of type `std::digest::sha256::Sha256`) is not Sendable

It is a `type value` of two arrays and two numbers; its siblings `Sha1` and `Sha512` are the same. Whoever hashes what comes
in pieces cannot go to another isolate half way.

**Workaround:** `ObjectReader` (`src/object/reader.kama`) is not `Sendable`. An `ObjectStore` is, so the isolate that reads
an object gets it itself.

### KNA-5 · LOW · A lock window may not drop an `Owned<Error>` once the program has a list of isolates

```kama
import { std::collections::DynamicArray, std::concurrent::Isolate, std::concurrent::Locked, std::memory::Owned };
type value Oops implements Error { int32 n; public ctor make(int32 n) { this.n = n; } public const fn string message() { return "oops"; } }
fn void work() { }
fn void change(ref int32 n) { Owned<Error> e = new Oops.make(n: n); n = 1; }
fn uint8 main() {
    DynamicArray<Isolate> running = DynamicArray.empty();
    Isolate i = spawn work();
    running.add(item: give i);
    Locked<int32> count = Locked.make(value: 0);
    borrow count.lock().value() as n { change(n: n); }
    return 0ui8;
}
```

> 10:0: error: a lock window may not wait or take another lock, and this one (`borrow count.lock().value()`) reaches `change` ->
> `Owned<Error>::kama_dtor` -> `std::collections::CapacityFull<std::concurrent::Isolate>::kama_dtor` ->
> `std::concurrent::Isolate::kama_dtor`, which waits

Without `running` it compiles. `CapacityFull<Isolate>` is an `Error` that waits when it is dropped, so from then on every
`Owned<Error>` may be one, though none here is. Code that takes a lock is refused for a list somewhere else in the program, and
nothing in the message points at the list.

**Workaround:** whatever parses, and so may drop an `Owned<Error>`, runs before the lock is taken.

**Fixed in 0.9.1392**: this program builds there. The workaround stays while the floor is 0.9.1331.

### KNA-6 · LOW · Called by its name from the PATH, kama does not find its std

`a.kama`, with an unpacked release's `bin` put on the PATH by hand (macOS):

```kama
import { std::collections::DynamicArray };
fn uint8 main() { DynamicArray<int32> xs = DynamicArray.empty(); return cast<uint8>(xs.length()); }
```

> `kama check a.kama`: cannot resolve module 'std::collections' (imported by …/a.kama) … which this compiler reads at lib

`/full/path/to/bin/kama check a.kama` is OK, and so is the name when the installer put it there: the selector in `~/.kama/bin` calls the
compiler by its path. The folder of the std seems to be taken from `argv[0]`, which is a bare `kama` here, though `selfExePath` in the driver
knows better. The same on 0.9.1331 and 0.9.1392 (2026-12-30).

**Workaround:** install it with the installer, or give the scripts in `tools/` the whole path in `KAMA`.

### KNA-2 · LOW · `T` is not inferred from a static call's result

```kama
import { core::println };
type value Oops implements Error { public int32 n; public const fn string message() { return "oops"; } }
type value Maker { public static fn Result<int32, Oops> build() { return Result::Ok(value: 7); } }
fn Result<int32, Oops> free() { return Result::Ok(value: 7); }
fn T must<T>(Result<T, Oops> r) { return match (give r) { case Ok(value: x): give x; case Err(error: e): { panic(msg: e.message()); } }; }
fn uint8 main() {
    int32 a = must(r: free());
    int32 b = must(r: Maker::build());
    println(s: "${a} ${b}");
    return 0ui8;
}
```

> 8:14: error: cannot infer type parameter 'T' from the call arguments

Line 7, the same call with a free function, infers it.

**Workaround:** the turbofish, `must::<int32>(r: Maker::build())`.

### KNA-3 · MED · A package's own tests cannot reach its internal modules

A library `gaplib` with `"hidden": { "visibility": "internal" }`, and its tests as a project of their own with
`"gaplib": { "path": ".." }`, as AGENTS.package.md says to do:

```kama
import { gaplib::hidden::secret };
fn uint8 main() { return secret() == 7 ? 0ui8 : 1ui8; }
```

> module `gaplib::hidden` is not visible from `gaplib_tests` — its `visibility` in `kama.json` does not name this module

`"visibility": ["gaplib_tests"]` is refused too: a list may only name modules of the same project. So a parser that is rightly
internal can be tested only through the public API, or made public.

**Workaround:** `tools/test.sh` copies `src/` and `tests/unit` into one project under `out/unit`, with a manifest made from
the package's own, and inserts there the one `friend` grant that a test needs. Errors then name the copy's paths. A list that may name a dependent by path, or a `tests` entry in the
manifest, would do away with it.

**On 0.9.1392** the project above is still refused, as one of `"kind": "tests"` too. But `kama test` runs the `@test` functions of the
package itself, and a file that begins with `file @compileFor(KAMA_TEST);` is in no other build, so a module of such files (`src/unit`)
reaches every internal one: tried with a small package, debug. An older kama refuses the whole package for that flag, so it needs a floor
of 0.9.1392.
