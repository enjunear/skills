# Protocol Buffers

Open this when protobuf construction, parsing, serialisation or message memory shows up in a profile, or when you are designing a `.proto` schema for a hot path.

Each section starts with a **Scope** line.
"Wire format" means the tip changes the encoded bytes and applies in every language.
"Schema" means it follows from the `.proto` design and applies everywhere, with costs that vary by runtime.
"C++ generated code" means the page's claim is about the C++ runtime only.

## Don't use protos for data you never serialise

**Scope.** Every language.

**Rule.** Keep data that is never sent or stored in plain native types.
Convert to and from protobuf at the I/O boundary only.

**Signal.** Message accessors, `add_*` calls or message constructors in a hot loop,
on values that are built, used and discarded inside one process.
Code review: a message type chosen for its debug printing or copyability.

**Caveat.** If the data is serialised anyway, a second native representation adds conversion code and a copy.
Convert only when the in-memory work between parse and serialise is the hot part.

The page's example: filling 1000 points and summing one coordinate took 17.4 µs with messages
and 0.8 µs with a `std::vector` of structs, about 20x.
Each message type also adds a few kilobytes of code and data to a C++ binary.

**Other languages.** TS: use plain objects or typed arrays for internal state,
and build the message at the edge.
ts-proto and protobuf-es v2 already generate plain-object message types, so the gap is smaller than in C++,
but a `Float64Array` or a struct-of-arrays still beats an array of message objects for numeric work.
Python: use a `dataclass` with `slots=True`, a tuple, or a numpy array.
Every protobuf field access in Python crosses into the runtime, so loops over message fields are slow.
Go: plain structs avoid the per-message bookkeeping fields and pointer-typed submessages.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Flatten unnecessary message hierarchies

**Scope.** Schema. The wire cost applies everywhere, the allocation cost varies by runtime.

**Rule.** Put a field directly on the message that needs it.
Do not wrap it in nested single-field messages for tidiness.

**Signal.** Chains like `a.b().c().count()` to reach one scalar.
Parse and serialise profiles that spend their time walking and allocating submessages.

**Caveat.** Field numbers and nesting are hard to change once data is stored or clients are deployed.
Apply this to new schemas, or add a flattened field alongside the old one.
Keep nesting that carries real structure or is reused across messages.

Each level of nesting costs a tag and a length on the wire, an object allocation on parse,
and one more hop for every parse, size and serialise pass.

**Other languages.** Same in TS, Python and Go.
Each submessage is a separate heap object and a length-delimited frame the decoder must enter.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Give frequent fields numbers 1 to 15

**Scope.** Wire format.

**Rule.** Assign field numbers 1 to 15 to the fields that occur most often, including elements of repeated fields.
In a performance-sensitive message, reserve a few low numbers for later.

**Signal.** A new or growing schema where a hot repeated or always-set field has a number of 16 or more.

**Caveat.** You cannot renumber a field once data exists.
The saving is one byte per occurrence, which only matters for fields that occur very often.

The tag is a varint of field number and wire type.
It takes one byte for numbers 1 to 15 and two bytes for 16 to 2047.
The page advises avoiding numbers of 2048 and above.

**Other languages.** Identical. The encoding does not depend on the language.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Pick the integer encoding by value distribution

**Scope.** Wire format.

**Rule.** Default to `int32` or `int64`.
Use `sint32` or `sint64` when values are often negative.
Use `fixed32` or `fixed64` for values that are usually large, such as hashes and random IDs.

**Signal.** Negative numbers in an `int32` or `int64` field.
A hash, fingerprint or random 64-bit ID in a varint field.
Varint decoding visible in a parse profile.

**Caveat.** Changing between varint and fixed types is not wire compatible, and neither is `int` to `sint`.
Choose at schema design time.
Fixed types waste space when most values are small.

A varint spends one byte per 7 bits of value.
A negative `int32` or `int64` is sign-extended and always takes 10 bytes.
`sint` types zigzag-encode, so small negative values stay small.
A `uint32` at or above 2^28 takes 5 bytes as a varint against 4 fixed,
and a 64-bit value at or above 2^56 takes 9 or 10 against 8 fixed.
Fixed-width values are also cheaper to encode and decode.

**Other languages.** Identical on the wire.
In JS runtimes 64-bit fields surface as `bigint` (the protobuf-es default), strings or `Long` objects depending on the generator and its options,
which costs more than a `number`.
ts-proto defaults to `number` (`forceLong=number`), which cannot hold values above 2^53 exactly.
Prefer 32-bit types when the range allows.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Pack repeated numeric fields

**Scope.** Wire format.

**Rule.** In proto2 files, mark repeated scalar numeric fields `[packed = true]`.
Prefer fixed-width element types when the decoder needs to pre-size the array.

**Signal.** A proto2 file with a `repeated` numeric field and no `packed` option.
proto3 and edition 2023 pack these by default.
In editions the switch is `features.repeated_field_encoding`, not `packed`.

**Caveat.** Only scalar numeric types can be packed, not strings, bytes or messages.
Packed varints still have to be decoded to count them, so only fixed-width elements give the exact count up front.

Unpacked encoding writes a tag before every element.
Packed encoding writes one tag, the payload length in bytes as a varint, then the values.
With fixed-width elements the element count is the length divided by the element size,
so the decoder can allocate once.

**Other languages.** Identical on the wire.
Conforming parsers accept both encodings for a packable field, so switching it on is safe for readers that are up to date.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Use bytes for binary data and large values

**Scope.** Wire format and every runtime.

**Rule.** Declare a field `bytes` unless it holds text that consumers treat as text.

**Signal.** A `string` field holding hashes, compressed data, images, serialised blobs or other opaque payloads.
UTF-8 validation or string decoding in a parse profile.

**Caveat.** `string` and `bytes` are encoded the same way, but generated APIs differ,
so the change touches every reader and writer.

`string` must hold valid UTF-8 and runtimes may validate it on parse or serialise.
`bytes` skips that.

**Other languages.** The gain is larger outside C++.
JS runtimes decode a `string` field from UTF-8 into a JS string, while a `bytes` field is a `Uint8Array`.
Python decodes `string` to `str` and leaves `bytes` as `bytes`.
Go validates UTF-8 for proto3 `string` fields.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Avoid copying large string and bytes fields

**Scope.** C++ generated code.

**Rule.** For large `string` or `bytes` fields, annotate the field so the parsed message refers to the input and does not copy it.
Use `[features.(pb.cpp).string_type = VIEW]` with an aliasing parse, or `[ctype = CORD]` when the data arrives and leaves as an `absl::Cord`.

**Signal.** `memcpy` or `std::string` allocation under parse for messages that carry blobs, such as images or documents.

**Caveat.** With `VIEW` and aliasing, the serialised input buffer must outlive the parsed message.
Cord performance depends on field length and access pattern, and the page says to benchmark it.

**Other languages.** The annotations are C++ only and other generators ignore them.
In Python and JS, the equivalent is at the application level.
Pass large payloads as `memoryview` or `Uint8Array` subarrays and avoid slicing them into new buffers.
Whether the runtime copies a `bytes` field on decode is up to that runtime, so measure before assuming.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Allocate messages on an arena

**Scope.** C++ generated code.

**Rule.** In C++, create request-scoped messages on a `google::protobuf::Arena`,
especially ones with repeated, string or submessage fields.

**Signal.** `malloc`, `free` and message destructors high in the profile around parse or message construction.

**Caveat.** Everything on an arena lives until the arena is destroyed,
so a long-lived arena that keeps receiving messages grows without bound.

Submessages and strings are heap-allocated even when the top-level message is on the stack.
An arena turns those into pointer bumps from contiguous blocks, and freeing becomes close to free.

**Other languages.** Does not translate as an API.
Python's default `upb` backend already allocates message data from arenas internally, and there is nothing to configure.
JS and Go messages are ordinary garbage-collected objects.
There, reduce garbage by parsing fewer fields or fewer messages.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Keep .proto files small

**Scope.** Schema. The page's claim is about C++ linking.

**Rule.** Split large `.proto` files so a consumer depends only on the messages it uses.
Use extensions or `Any` to avoid a hard dependency on a file with many message types.

**Signal.** Binary size or link time dominated by generated protobuf code for messages the binary never touches.

**Caveat.** `Any` adds a type URL and a second parse step, so keep it off hot paths.

In C++, using one symbol from a generated file makes the linker pull in the whole file.

**Other languages.** Python has the same shape of cost at import time.
Importing a `_pb2` module loads the whole file's descriptors and those of every file it imports.
For TS, check the bundle.
Generators that emit one module-level export per message can be tree-shaken, class-registry styles often cannot.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Keep long-lived messages in serialised form

**Scope.** Every language.

**Rule.** If a process holds many messages in memory for a long time and reads them rarely,
store the encoded bytes and parse on access.

**Signal.** A heap profile dominated by message objects in a cache or index.
The page puts the in-memory size of a C++ message at often 5x its wire size, spread over many cache lines.

**Caveat.** Each access now pays for a parse.
This is wrong for messages that are read often, unless you pair it with a subset message.

**Other languages.** Applies directly and usually more strongly.
Store `bytes` in Python, `Uint8Array` or `Buffer` in Node, `[]byte` in Go.
One buffer per message is also far less work for a garbage collector than a tree of objects.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Replace map fields with repeated key-value messages

**Scope.** C++ generated code. The wire format is the same either way.

**Rule.** Declare `repeated Entry` with explicit `key` and `value` fields in place of `map<K, V>`.
If you need lookups, build a native map from the entries after parsing.

**Signal.** Protobuf map internals in a parse, serialise or copy profile.

**Caveat.** You lose generated map accessors and must handle duplicate keys yourself.
The page states the performance problem without numbers, so benchmark before converting an existing schema.

A map field is encoded as a repeated entry message with the key in field 1 and the value in field 2,
so the two declarations are wire compatible.

**Other languages.** Not established.
In Python, Go and JS a map field becomes the runtime's map type, and that may be exactly what you would build by hand.
Measure before applying this outside C++.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Parse with a subset message

**Scope.** Every language. It relies on the wire format's handling of unknown fields.

**Rule.** To read a few fields of a large message, define a second message type
that declares only those fields with the same numbers and types, and parse the bytes with it.
Tell the parser to discard unknown fields when you will not re-serialise.

**Signal.** Parse time dominated by a large message of which the code reads two or three fields.

**Caveat.** The subset definition must be kept in step with the original's field numbers and types.
Encode that as a test that round-trips a full message through the subset type.
If unknown fields are discarded, re-serialising the subset message loses data.

```proto
message OrderSummary {   // reads the same bytes as the 100-field Order
  int64 id = 1;
  int32 status = 88;
}
```

The parser skips undeclared fields by wire type without building objects for them.

**Other languages.** Works in any conforming runtime.
Go: `proto.UnmarshalOptions{DiscardUnknown: true}`.
ts-proto drops unknown fields unless its `unknownFields` option is on.
protobuf-es retains them unless `fromBinary` is passed `{ readUnknownFields: false }`.
Python's runtime retains unknown fields, which costs some memory but still skips building the submessages.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>

## Reuse message objects across iterations

**Scope.** C++ generated code, with a partial Go equivalent.

**Rule.** Declare the message outside the loop and clear or re-parse it each iteration,
so its allocated storage is reused.

**Signal.** A loop that constructs, fills and destroys the same message type per iteration,
with allocation under it in the profile.

**Caveat.** A reused C++ message keeps its high-water-mark memory.
One very large iteration leaves that memory held until the object is destroyed.

**Other languages.** Go: calling `proto.Reset` and unmarshalling into the same struct saves the top-level allocation only.
TS: does not translate, because decode functions return a new object each time.
Python: reusing one message object with `Clear()` or `ParseFromString` is possible, but the saving is unverified, so measure.

**Source.** <https://abseil.io/fast/hints.html#protobuf-advice>
