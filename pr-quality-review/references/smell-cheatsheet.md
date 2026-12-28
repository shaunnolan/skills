# Code Smell Cheatsheet

Reference rubric loaded by the `pr-quality-review` skill during PR maintainability reviews.

## How to Use This Rubric

- **Diff-scoped only:** Flag smells introduced or worsened by the PR diff—ignore untouched surrounding code unless asked for a broader audit.
- **Require a concrete cost:** Only report a smell when it creates a real readability, defect, coupling, or change-risk hazard—never just because a textbook label technically fits.
- **Respect `AGENTS.md`:** Never recommend single-implementation interfaces, premature factories, or flag-heavy DRY helpers that contradict "boring over clever" and one-way dependency rules.
- **URLs are for humans:** Include Refactoring.Guru links strictly as "read more" references in review findings, not as instructions to fetch at runtime.

---

## 1. Bloaters

| Smell | Detection trigger | False-positive guard (skip when...) | Preferred fix | Reference |
| :--- | :--- | :--- | :--- | :--- |
| **Long Method** | Mixes multiple distinct responsibilities (e.g., validation, domain math, formatting, I/O) or forces excessive scrolling to trace one flow. | It's a flat, sequential pipeline, a clean `switch` expression, or a declarative config/mapping block with low nesting. | Extract a cohesive helper **only** to isolate pure logic from I/O, enable reuse, or name a non-obvious step. | [Refactoring.Guru](https://refactoring.guru/smells/long-method) |
| **Large Class** | Coordinates unrelated state or workflows, has high fan-out across unrelated dependencies, or keeps growing across multiple unrelated PRs. | It's a cohesive state machine, DTO/record family, or generated code file. | Split along genuine responsibility boundaries (e.g., pure rules vs. I/O orchestration). | [Refactoring.Guru](https://refactoring.guru/smells/large-class) |
| **Primitive Obsession** | Uses raw strings, ints, magic sentinels (`-1`, `""`), or untyped dictionaries for core domain concepts with invariants or units (e.g., kg vs. lb, currency, IDs). | It's a simple boundary DTO, local loop counter, or one-off UI formatting value. | Introduce a small value object (`readonly record struct` / branded type) or explicit union/result type. | [Refactoring.Guru](https://refactoring.guru/smells/primitive-obsession) |
| **Long Parameter List** | 4–5+ positional parameters, especially multiple consecutive primitives/booleans that are easy to swap at call sites. | It's a required constructor for DI dependencies or a framework-mandated callback signature. | Group naturally co-varying inputs into a narrow request/options record. | [Refactoring.Guru](https://refactoring.guru/smells/long-parameter-list) |
| **Data Clumps** | The same 3+ fields or parameters travel together across multiple methods or signatures (e.g., `startDate`, `endDate`, `timezone`). | They appear together only once in a single function. | Extract a small cohesive value type representing that concept. | [Refactoring.Guru](https://refactoring.guru/smells/data-clumps) |

---

## 2. Object-Orientation Abusers

| Smell | Detection trigger | False-positive guard (skip when...) | Preferred fix | Reference |
| :--- | :--- | :--- | :--- | :--- |
| **Repeated Switch / Conditional** | The same `switch`/`if-else` branching on a type or enum is duplicated across multiple files and must stay in sync. | It's a single exhaustive `switch` expression over a closed union/enum (often the clearest option). | Centralize the mapping in one place—or use polymorphism **only** when 2+ real implementations vary together. | [Refactoring.Guru](https://refactoring.guru/smells/switch-statements) |
| **Temporary Field** | Fields/properties are populated only in certain code paths and left null/default otherwise, forcing null checks everywhere. | It's an intentionally lazy-cached value or explicit builder state isolated to one internal type. | Model the distinct states with explicit result/union types or pass the data as a method parameter. | [Refactoring.Guru](https://refactoring.guru/smells/temporary-field) |
| **Refused Bequest** | A subclass overrides methods to throw `NotSupportedException`, no-op, or ignore inherited behavior. | It's adapting a required third-party/framework base class where no composition alternative exists. | Replace inheritance with composition; share only the common helper or contract. | [Refactoring.Guru](https://refactoring.guru/smells/refused-bequest) |

---

## 3. Change Preventers

| Smell | Detection trigger | False-positive guard (skip when...) | Preferred fix | Reference |
| :--- | :--- | :--- | :--- | :--- |
| **Divergent Change** | One module or class is modified for multiple unrelated reasons in the same PR (e.g., pricing rules + HTTP mapping + persistence). | It's a small vertical-slice handler where everything fits clearly on one screen. | Separate pure domain logic from transport and persistence edges. | [Refactoring.Guru](https://refactoring.guru/smells/divergent-change) |
| **Shotgun Surgery** | A single small behavior change requires coordinated edits across many files/layers just to pass a new field or enum value through. | It's a legitimate rename or new required domain property propagated through typed contracts. | Consolidate the duplicated rule or flatten unnecessary pass-through layers. | [Refactoring.Guru](https://refactoring.guru/smells/shotgun-surgery) |

---

## 4. Dispensables *(especially common in AI-generated PRs)*

| Smell | Detection trigger | False-positive guard (skip when...) | Preferred fix | Reference |
| :--- | :--- | :--- | :--- | :--- |
| **Comments (Noisy / Restating)** | Inline comments narrate *what* obvious syntax does (`// increment counter`) or preserve dead commented-out code. | Comments explain *why* (invariants, ordering constraints, platform quirks, workarounds, or XML docs on public APIs). | Delete redundant/commented-out lines; rename variables/helpers for clarity instead. | [Refactoring.Guru](https://refactoring.guru/smells/comments) |
| **Duplicate Code** | The same non-trivial business rule or invariant is copied across changed files and will break if only one copy is updated. | Two short snippets merely look similar today but serve different reasons to change (avoid wrong-abstraction DRY). | Extract one shared helper with a clear contract—never a flag-driven mega-function. | [Refactoring.Guru](https://refactoring.guru/smells/duplicate-code) |
| **Lazy Class / Wrapper** | A new class, mapper, or single-use helper exists only to forward calls to another type without adding logic, policy, or a real test seam. | It's an intentional anti-corruption layer isolating an external/volatile third-party API. | Inline the wrapper and call the underlying type directly. | [Refactoring.Guru](https://refactoring.guru/smells/lazy-class) |
| **Dead Code** | Newly unused variables, parameters, private helpers, unreachable branches, or obsolete flags left behind by the PR. | It's a public API surface kept intentionally for backwards compatibility or a documented feature flag. | Remove unused code immediately. | [Refactoring.Guru](https://refactoring.guru/smells/dead-code) |
| **Speculative Generality** | Single-implementation `IService` interfaces, premature factories/strategies, unused generic type parameters, or unrequested config hooks. | There are 2+ real implementations today, or the interface is a genuine test seam at an I/O boundary (clock, HTTP, storage). | Delete the extra layer and use the concrete type until a second real use case appears. | [Refactoring.Guru](https://refactoring.guru/smells/speculative-generality) |

---

## 5. Couplers

| Smell | Detection trigger | False-positive guard (skip when...) | Preferred fix | Reference |
| :--- | :--- | :--- | :--- | :--- |
| **Feature Envy** | A method repeatedly reaches into another object's properties/state to compute a result, using very little of its own class's data. | It's a dedicated formatter, serializer, or mapper whose sole job is translating a DTO. | Move the computation onto the type that owns the data (or into a pure domain function). | [Refactoring.Guru](https://refactoring.guru/smells/feature-envy) |
| **Inappropriate Intimacy** | Two modules reach directly into each other's internal state, private conventions, or storage layout. | They are tightly related types within the same small module with a single owner. | Define a narrow public contract between them and keep internal representation private. | [Refactoring.Guru](https://refactoring.guru/smells/inappropriate-intimacy) |
| **Message Chains** | Long train-wreck chains (`a.B().C().D().Value`) coupling callers to intermediate object graphs. | It's a fluent builder, LINQ pipeline, or intentional immutable transform chain. | Expose a focused method/property at the boundary so callers don't navigate internal structure. | [Refactoring.Guru](https://refactoring.guru/smells/message-chains) |
| **Middle Man** | A class or service where most methods do nothing except delegate 1:1 to another injected dependency. | It's a deliberate facade simplifying a complex subsystem or enforcing cross-cutting concerns (auth, logging, caching). | Remove the middle man and inject/call the real collaborator directly. | [Refactoring.Guru](https://refactoring.guru/smells/middle-man) |

---

## 6. AI-Specific Smells *(project additions)*

| Smell | Detection trigger | False-positive guard (skip when...) | Preferred fix |
| :--- | :--- | :--- | :--- |
| **Flag Soup** | Adding boolean parameters (`isWarmup`, `skipValidation`, `includeExtras`) to bend an existing function into handling unrelated modes. | A single clear option inside a private helper with two trivially related paths. | Split into explicit, domain-named functions or use a small discriminated union/options record. |
| **Silent Fallback / Swallowed Error** | Broad `catch (Exception)` returning default/empty values, or null-forgiving operators (`!`) / `@ts-ignore` / `#pragma warning disable` added to silence warnings. | Explicit boundary parsing with typed error reporting and logging. | Let unexpected errors surface, validate at the boundary, and fix the root type/nullability issue. |
| **Green-Washed Tests** | New tests only verify mock invocations on internals, or existing tests are skipped/weakened/deleted to make the suite pass. | Verifying an outbound side effect (e.g., email sent, notification cancelled) at an external boundary. | Assert observable outputs, state transitions, and boundary invariants instead. |
