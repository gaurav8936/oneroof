# The rail: Work · Build · Run · Learn, 17 places

The rail is laid out for a development environment: three groups, each under a small label (— WORK —, — BUILD —,
— RUN —) with a wider gap between groups, then a line under Ship and the **LEARN** group: the **Emulator** (a whole
agent system running on this Mac, 2.0.16) and **Learn**. Settings sits alone at the foot. From 850 pt tall every place
shows; in a shorter window the list scrolls and the foot stays.

| Group | Place | Key | What it holds |
|---|---|---|---|
| **Work** · your desk, today | Home | ⌃⌘1 | The front page: what needs you, what runs, tonight |
| | Inbox | ⌃⌘2 | Questions and asks from agents (badge: waiting) |
| | Sessions | ⌃⌘3 | Every agent session, by window |
| | Projects | ⌃⌘4 | Linear projects and tickets |
| **Build** · design and prove a system | Intake | ⌃⌘I | The contract with the customer: use cases, intent classification, channels and APIs, restrictions, customer controls, input safety |
| | Tools | ⌃⌘L | Every tool recipes and agents call: contracts, try a call, tests, MCP servers and connector actions (2.2.0, help page 22) |
| | Factory | ⌃⌘P | The playbook: teams of agents (recipes) for a kind of task |
| | Agents | ⌃⌘A | The record: every agent and account, signed in, limits, cost, how each does on our work |
| | Evals | ⌃⌘8 | The exam: test models and agents on benchmarks |
| | Train | ⌃⌘R | Training jobs inside the data boundary, datasets, the model registry, what to label next |
| **Run** · operate it and deliver it | Loops | ⌃⌘6 | Work that runs by itself |
| | Trace | ⌃⌘9 | Every agent action: History (its first tab), Traces, Cost and Settings (help 27) |
| | Resources | ⌃⌘5 | Memory, CPU, sessions and processes on this Mac |
| | Ship | ⌃⌘S | Package checks, promotion, deploys, bundles and the way back |
| **Learn** · under a line below Ship | Emulator | ⌃⌘E | A whole agent system (Acme 2015 or your project) running on this Mac: real code, recorded models |
| | QA | ⌃⌘X | Drives and judges the whole system: stories, faults, the Ship gate (was **Trials**; old menus, `roof trials` and saved windows still work, 2.2.0) |
| | Experiments | ⌃⌘M | One step × every request × every model: plan, run, the matrix and the frontier (2.2.0; help page 24) |
| | Learn | ⌃⌘7 | The Agentic Engineering course, papers, influences |
| | Settings | ⌘, | Agents, seats, appearance, notifications, shortcuts |

Agents sits next to Evals because both measure: Agents is the running record of how each agent and model does on your
own work, Evals the exam you set it. No shortcut moved: every place keeps its key. Intake's ⌃⌘I was free (no menu item
or macOS default uses it). History's ⌃⌘9 opens Trace on History, and a window saved on History opens on Trace. Factory
is ⌃⌘P (for playbook) because macOS keeps ⌃⌘F for full screen. Hover a group's label for what the group is for.

**Spacing.** The places spread out to fill a tall window and tighten in a short one: first the space between places,
then the gaps between groups, then the buttons. The group labels never shrink, so the groups stay apart at every
height. Only below that does the list scroll; the foot (Settings) always shows.

**Planned places** carry a grey PLANNED tag on the rail. Their page says what the place is for, what is coming, where
the nearest thing lives today (buttons), and the Linear tickets that build it.

## Intake: the contract with the customer

Intake is where a system's promise to its customer will be written down before anything is built: the use cases (with
examples it must handle and ones it must refuse), how requests are classified into intents and routed, the channels
and APIs requests arrive on, what the system may never do, what the customer can switch on or off, and the input-safety
checks (prompt injection, personal data, abuse) that run before anything reaches an agent. Until it lands, write the
contract as a work item (**Projects › + New work item**, ⌃⌘N) and prove it in **Evals**. Ticket: LAB-2453.

**The step-1 icon row** in the toolbar shows all 14 places as small icons, in the rail's order and groups (Work · Build
· Run, Learn at the end), with a thin line between the groups. Planned places are drawn faded. Hover an icon for its name and
shortcut. The Sessions column is about 425 pt wide at step 1, so the whole row fits above it.

## Agents: the record

The Agents page keeps the performance record of every agent and model on your own work. It reads the last 30 days of
Claude Code and Codex transcripts on this Mac, from every account folder (`~/.claude*`, `~/.codex*`), and turns each
session into one **work record**: the agent, account and model, the kind of task (one of 11: Build, Fix, Change, Test,
Review, Research, Write, Design, Data and ML, Ops, Plan), the tickets it names, tokens per model, active time (gaps
over 5 minutes do not count), your turns, and whether it ended on the agent's answer. Only files that changed since
the last read are read again; the records stay on this Mac (`agents-records.json` in One Roof's data folder) and hold
numbers, ids and the first line of your ask, never the transcript.

**The matrix** puts the kinds of task in rows and agent · model in columns. Each cell shows the share that finished,
the share whose ticket reached QA or Shipped (with how many tickets that rests on), the typical tokens and minutes,
your turns per record, and **n**, the number of records. Under 5 records a cell says "not enough yet" and is never
ranked; ✓ marks the best cell in a row among those with enough. Compare within a row only. Click a kind to see its
recent work records. The kind is a guess from the ticket's type and your first ask for now; a classifier you can
correct comes next (LAB-2386), with Kimi and Antigravity transcripts and live collection (LAB-2383).

## Factory: recipes

A recipe is a team of agents for a kind of task: the **roles** and which agent and model plays each, the **pattern**
they work in, the **finish line** (a command that exits 0 when the task is done, and where the result goes: QA, a pull
request or a report) and the **budget** (minutes, dollars, rounds, parallel parts up to 3). Five are built in, one per
pattern:

| Recipe | Pattern | Team |
|---|---|---|
| Build it, another agent checks it | Maker → checker | Claude builds, Codex reviews |
| Ticket from plan to write-up | Pipeline | Claude plans, builds and writes up; Codex tests |
| Sweep a list of small bugs | Fan-out → merge | Claude splits and merges; Kimi fixes, 3 at a time |
| Two answers and a judge | Two answers → judge | Claude (Opus) and Codex answer; Claude (Sonnet) judges |
| Fix until the tests pass | Loop until the check passes | Claude fixes, Codex confirms; 5 rounds |

Your own recipes are JSON files in `~/Library/Application Support/OneRoof/recipes/` (Factory › Recipes folder). Copy a
built-in with **Copy as JSON**, change it, save it there and press **Reload**. A recipe that cannot run says why (for
example, a checker on the same agent and model as the maker). 

### Run a recipe on a task

Open a recipe and press **Run on a task**. Give a Linear ticket (its id and title) or type an ask, what "done" means,
and the repo. One Roof makes a worktree for the run (`<repo>/.worktrees/factory-<id>`, branch `wt/factory/<id>`),
turns the recipe into a plan with one step per role, and opens it on the plan screen. Nothing starts until you press
**Approve**; you can edit any step first. A recipe that uses an agent with no signed-in account on this Mac says so
and does not run.

The steps run as sessions, like any objective. Each role leaves a handoff for the next one with four headings (Did, Files, How to check, Left); a run's page names any role that left one out. The checker, tester
and judge answer with a verdict file (`VERDICT: PASS` or `VERDICT: FAIL` and the reasons); a role that leaves no verdict
counts as a fail, never a pass. In **maker → checker** and **loop until the check passes**, a FAIL sends the work back
to the maker with the reasons, as a new round, up to the recipe's rounds. When the team is done, One Roof runs the
**finish line** in the worktree. If it passes and the result is QA, the ticket moves to QA with the evidence (team,
verdicts, the check's output); every run also writes `factory-report.md` in its run folder. One Roof never pushes or
merges the branch: you land it.

Each recipe lists its runs (status, rounds, time, why it ended) with its pass rate, and **Stop** ends a run. A run that
uses up its minutes stops with a report. The arrow by a run opens its page: the team, rounds, every verdict, the
finish line's output, how it ended and where the result went. **Discard** rolls a finished run back: its worktree and
branch are removed (nothing was landed); the record stays.

**Fan-out → merge** runs too: the splitter writes the parts (`parts.json` in the run folder: an id, what to do and
the files for each, at most 12); each part gets its own worktree (`…/factory-<id>-<part>`, branched from the run) and
a worker, at most 3 at once; the merger merges the parts' branches into the run's worktree and the finish line checks
the whole.
