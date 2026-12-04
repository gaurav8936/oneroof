# The studio: build, prove and ship an agent system

One Roof is the studio where an agent system is designed, proven and shipped. *The Agent System Blueprint* describes
such a system in six stages (Intake, Factory, Agents, Evals, Train, Ship) and 85 capabilities. Each of those places in
One Roof does two things:

1. **It drives a connected system.** A system is the runtime of an agent system built on the blueprint. The first is
   Acme Lab, the lab's fictitious utility, which runs on this Mac at `http://localhost:8113` (`docker compose up -d` in
   its repo). Pick the system at the top of any studio place; **Add a system** adds another by its address (a hosted
   one takes a token, sent as a bearer header). **Refresh** reads every endpoint again; hover it for how long each call
   took.
2. **It shows the stage's capabilities** at the foot of the page, each with its evidence:

| Tag | Means |
|---|---|
| LIVE | proved on the connected system: an endpoint answered, or a real answer contains the field |
| ONE ROOF | One Roof itself provides it (for example the five recipe patterns, Wilson intervals, the model registry) |
| UNPROVEN | no evidence yet; for Intake, send one request in **Try a request** |
| MISSING | the system does not have it yet; the tag names the ticket that adds it |

Nothing is marked LIVE without evidence from the system itself. Click a capability for what it is and how Acme Lab
shows it.

## Intake

- **Try a request:** pick the channel (REST, upload, mailbox, webhook), give the sender and the text, attach files.
  One Roof checks the request's shape first (a mailbox needs an address, an upload needs a file, 25 MB per file), then
  sends it. The answer shows the decision (route, person or refuse) and the reason, each intent with its score, the
  restrictions it hit, the controls that applied, every safety check, the file's hash and, for a PDF, how the
  document reader judged it.
- **Use cases:** the system's menu, each with its recipe, channels and data class. The switch turns a use case on or
  off on the system (written to its controls and its audit log).
- **Intents** with their risk; restricted ones are marked.
- **Customer controls:** the stop switch, small-model refinement, thresholds, approval limits, budgets and data classes.
- **Audit:** the newest entries.
- **Design a contract:** write a system's intake contract (use cases with their recipe and channels; intents with
  their use case, risk, decision (route, person or refuse), keywords and examples) as JSON, starting from the
  connected system, a starter or a file. One Roof checks it as you type (unique ids, every intent's use case exists,
  restricted and high-risk intents never route to agents, an `out_of_scope` intent exists, at least two examples and
  a keyword per intent) and runs every example through the runtime's own keyword rules (a phrase weighs 0.6, a word
  0.45, hits combine): recognised above the threshold, only as the best guess, or missed. **Export** writes
  `use_cases.json` and `intents.json` in the shape the system reads, and the contract itself.

## Factory

Above the recipe library (see *The rail and planned places*), the studio adds the system's side:

- **Review queue:** cases waiting for a person. **Approve**, **Correct**, **Reject** or **Escalate** writes the
  decision (with the reviewer's name) to the system; it lands in its record as a reviewer verdict.
- **Cases:** every case with its state; click one for its steps (role, agent, model, result, how it was decided,
  citations, cost, time) and its warrant.
- **The system's recipes:** roles, models and budgets as the runtime runs them.

## Agents

Under the performance record: **Agent definitions** (One Roof's own agents and the system's, each with model, serving,
harness, tools, permissions), the **model catalogue** sorted into closed, open-weight, classic and code, with the data
classes each may see, and the system's own record per step.

## Evals

**System exams** (top right of Evals) lists the system's golden sets. **Run** runs one (a sample: 60 intents, 10
dockets or documents). Every metric shows its rate, its 95% Wilson interval and n, recomputed by One Roof from the
counts. A set passes its gate only when every must-pass bar is met; a bar with no data fails.

## Train

- **New training job:** one of five templates (classic model, fine-tune, continued pre-training, preference or RL,
  distil and quantise), the command (it prints `METRIC name=value` lines), the folder, the dataset and its data class,
  where it runs, and its budget. **Restricted data trains only inside the customer**; confidential data on this Mac or
  inside the customer. One Roof starts jobs on this Mac and stops them at their minutes; for another target, copy the
  command.
- **Jobs:** status, time and metrics; **A** and **B** compare two runs side by side; **Register model** adds a finished
  job's output to the registry.
- **Datasets:** a version is the content hash of its files, with its item count, data class and held-out kinds.
- **Model registry:** every version with its dataset, job, exam numbers and the version it came from.
- **Label next:** the cases to label first: where a person rejected or corrected the system, then those routed to a
  person, then the review queue.
- **Export the record:** the system's work records as JSON lines, de-duplicated, with emails, phone numbers and account
  numbers replaced.

## Ship

- **Package:** the system's manifest (images, install path) and its checks: every image pinned, no secret values,
  configuration from env, exams named, an install path.
- **Promote:** allowed only when every exam with a bar passes and the package checks are clean; otherwise the reasons.
- **Deploys:** where the system runs (hosted staging and production, a customer VM).
- **Bundles:** **Download this version** keeps the installable bundle by version; the previous one is always one
  install away.

What One Roof keeps: systems in `studio-systems.json`, call timings in `studio-perf.json`, jobs and datasets in
`studio-train/`, the registry in `studio-registry.json`, bundles in `studio-bundles/`, all in One Roof's data folder.
