#!/usr/bin/env node
// Outils de mission du cockpit — écrit sur le disque par le cockpit.
import { mkdirSync, writeFileSync, readFileSync, existsSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import { homedir } from "node:os";

const DIR = join(homedir(), ".config", "cockpit", "orchestrator");
mkdirSync(DIR, { recursive: true });

// La mission vient de l'environnement : un maître ne peut agir que sur la
// sienne, quoi qu'il écrive dans ses arguments.
const MISSION = process.env.COCKPIT_MISSION_ID ?? "";

const send = (message) => process.stdout.write(`${JSON.stringify(message)}\n`);

async function call(tool, input) {
  const id = `${Date.now()}-${Math.random().toString(16).slice(2, 8)}`;
  writeFileSync(
    join(DIR, `${id}.call`),
    JSON.stringify({ id, mission: MISSION, tool, input, at: new Date().toISOString() }),
  );

  const answerPath = join(DIR, `${id}.result`);
  // Créer un worktree et démarrer un agent prend quelques secondes ; deux
  // minutes laissent la place sans laisser le maître attendre indéfiniment.
  for (let waited = 0; waited < 120_000; waited += 200) {
    if (existsSync(answerPath)) {
      const answer = JSON.parse(readFileSync(answerPath, "utf8"));
      unlinkSync(answerPath);
      return answer;
    }
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  return { ok: false, error: "Cockpit did not answer." };
}

const QUESTIONS = {
  type: "array",
  description:
    "This round's open decisions, 5 at most: only those whose prerequisites are settled. Each with the answer you recommend, worded so that \"yes\" accepts it. Empty when no decision is left open.",
  items: {
    type: "object",
    properties: {
      question: { type: "string" },
      recommendation: { type: "string", description: "The answer you recommend, and why in a few words." },
    },
    required: ["question", "recommendation"],
  },
};

const TOOLS = [
  {
    name: "understand",
    description:
      "Guided mission, first step: submit what you understood of the ticket, and this round's questions. 10 lines at most, for someone discovering the ticket — what is asked, why, what is out of scope. No plan. Facts you look up yourself; decisions go in `questions`, each with your recommendation. Propose the domain terms to fix in `terms`. The user answers or approves: wait for their message, then submit the next round until no decision is left open.",
    inputSchema: {
      type: "object",
      properties: {
        summary: { type: "string", description: "The summary, one idea per line, 10 lines at most." },
        questions: QUESTIONS,
        terms: {
          type: "array",
          description:
            "Domain terms to fix, specific to this project (never general programming concepts). Approved with the understanding, they go into GLOSSARY.md and every worker's instructions.",
          items: {
            type: "object",
            properties: {
              term: { type: "string", description: "The canonical word." },
              definition: { type: "string", description: "What it IS, in one or two sentences." },
              avoid: { type: "array", items: { type: "string" }, description: "Words not to use for it." },
            },
            required: ["term", "definition"],
          },
        },
      },
      required: ["summary"],
    },
  },
  {
    name: "spec",
    description:
      "Guided mission, second step, once your understanding is approved: submit the product spec — what we build and how we will know it works, from the user's side. No file paths, no code. The user approves or corrects: wait for their answer before `plan`.",
    inputSchema: {
      type: "object",
      properties: {
        problem: { type: "string", description: "The problem, from the point of view of who lives it." },
        solution: { type: "string", description: "The solution, from the same point of view." },
        stories: {
          type: "array",
          items: { type: "string" },
          description: "\"As a <actor>, I want <feature>, so that <benefit>\" — one per behaviour, extensive, 20 at most.",
        },
        seams: {
          type: "array",
          items: { type: "string" },
          description:
            "Where the behaviours will be tested: public boundaries, existing ones first, the highest possible, as few as possible (6 at most). Say what each one catches.",
        },
        outOfScope: { type: "array", items: { type: "string" }, description: "What this mission will not do." },
        questions: QUESTIONS,
      },
      required: ["problem", "solution", "stories"],
    },
  },
  {
    name: "plan",
    description:
      "Submit the mission breakdown: tracer-bullet tasks, each with its acceptance criteria, its dependencies and, when a seam reaches it, the command that proves it. The tasks then wait for the user's approval: nothing starts before that.",
    inputSchema: {
      type: "object",
      properties: {
        summary: { type: "string", description: "The plan in a few sentences." },
        tasks: {
          type: "array",
          description: "One entry per worker.",
          items: {
            type: "object",
            properties: {
              id: { type: "string", description: "A short id of your choice (letters, digits, -), used by `after`." },
              role: { type: "string", description: "Catalog role: backend, frontend, qa, review." },
              title: { type: "string" },
              brief: {
                type: "string",
                description: "Complete instructions as behaviour and contracts (types, shapes), what is out of scope. No file paths.",
              },
              acceptance: {
                type: "array",
                items: { type: "string" },
                description:
                  "What must be true when the task is done, each checkable on its own. Required for every task that implements.",
              },
              check: {
                type: "string",
                description:
                  "Command run from the repository root that proves the criteria: it must fail on the worker's `test(red):` commit and pass on the delivered branch. Empty when no automated seam reaches the behaviour.",
              },
              after: {
                type: "array",
                items: { type: "string" },
                description: "Ids of the tasks that must deliver first. Their branches are merged into this task's worktree.",
              },
              scope: {
                type: "array",
                items: { type: "string" },
                description: "Paths this task may write to. File edits elsewhere are refused, and a branch that changes anything else is not merged.",
              },
              base: { type: "string", description: "Starting branch; empty = integration branch. Prefer `after`." },
              branch: { type: "string" },
            },
            required: ["role", "title"],
          },
        },
      },
      required: ["summary", "tasks"],
    },
  },
  {
    name: "retro",
    description:
      "Before the pull request: propose how to improve the agents' environment so the next mission avoids what this one went through — reworks, gate failures, review findings, time lost finding things. Most severe first. A mistake a machine can detect becomes a `check` (with its command), a judgement call becomes a `standard` for the review, a hard-to-find place becomes a `navigation` pointer. The user decides what to adopt.",
    inputSchema: {
      type: "object",
      properties: {
        items: {
          type: "array",
          items: {
            type: "object",
            properties: {
              kind: { type: "string", enum: ["check", "standard", "navigation"] },
              text: { type: "string", description: "What happened, and what this would prevent." },
              command: { type: "string", description: "For a `check`: the command to add to the repository gates." },
            },
            required: ["kind", "text"],
          },
        },
      },
      required: ["items"],
    },
  },
  {
    name: "status",
    description: "State of the mission and of each of its tasks.",
    inputSchema: { type: "object", properties: {} },
  },
  {
    name: "spawn",
    description:
      "Creates the branch and worktree of an approved task, then launches its worker. Refused until the plan is approved.",
    inputSchema: {
      type: "object",
      properties: { taskId: { type: "string" } },
      required: ["taskId"],
    },
  },
  {
    name: "rework",
    description:
      "Sends a task back for rework with what is wrong with it. Call it when QA or a review rejects: the task restarts in its worktree, its work intact, and the checks will judge again afterwards. This is how a verdict travels down to whoever must fix it.",
    inputSchema: {
      type: "object",
      properties: {
        taskId: { type: "string" },
        reason: {
          type: "string",
          description:
            "What must be fixed, precisely: this text is appended to the worker's instructions, and the worker will not have read the report.",
        },
      },
      required: ["taskId", "reason"],
    },
  },
  {
    name: "collect",
    description: "What a task produced: commits and files touched.",
    inputSchema: {
      type: "object",
      properties: { taskId: { type: "string" } },
      required: ["taskId"],
    },
  },
  {
    name: "report",
    description:
      "Records the mission report: what was done, how it works, where to look, how to verify it. Write it for someone who did not follow the work.",
    inputSchema: {
      type: "object",
      properties: {
        summary: {
          type: "string",
          description:
            "In Markdown, short and concrete: what changes for the user, the entry points in the code, the contracts between the parts, what one needs to know to pick it up.",
        },
      },
      required: ["summary"],
    },
  },
  {
    name: "pr",
    description:
      "Opens the pull request of the integration branch, closes the mission and cleans up the worktrees. Only call it once everything is integrated and approved. If the team opens its PRs with a repository command, the tool gives it back to you on the first call: run it, then call `pr` again with `url`.",
    inputSchema: {
      type: "object",
      properties: {
        title: { type: "string" },
        body: { type: "string", description: "What the mission changes, and how to verify it." },
        base: {
          type: "string",
          description:
            "Branch to base the PR on. Only fill it in if the mission extends work in progress: the PR then stacks on top of it and only shows what the mission adds. Empty = the repository's default branch.",
        },
        url: {
          type: "string",
          description:
            "URL of a pull request that is already open — the one the team command just produced. When set, Cockpit opens nothing: it closes the mission on this PR.",
        },
      },
    },
  },
  {
    name: "integrate",
    description:
      "Merges the delivered branches into the integration branch. Returns the conflicts to resolve, without forcing anything. When the repository declares checks, a task is merged only once they pass: failed ones come back in `gatesFailed` with their output (send them to `rework`), running ones in `gatesPending`. A task whose branch changes files outside its scope comes back in `scopeFailed` with those files (send it to `rework` too).",
    inputSchema: { type: "object", properties: {} },
  },
];

process.stdin.setEncoding("utf8");
let buffer = "";
process.stdin.on("data", async (chunk) => {
  buffer += chunk;
  const lines = buffer.split("\n");
  buffer = lines.pop() ?? "";

  for (const line of lines) {
    if (!line.trim()) continue;
    let message;
    try {
      message = JSON.parse(line);
    } catch {
      continue;
    }

    if (message.method === "initialize") {
      send({
        jsonrpc: "2.0",
        id: message.id,
        result: {
          protocolVersion: "2024-11-05",
          capabilities: { tools: {} },
          serverInfo: { name: "cockpit-mission", version: "1.0.0" },
        },
      });
    } else if (message.method === "tools/list") {
      send({ jsonrpc: "2.0", id: message.id, result: { tools: TOOLS } });
    } else if (message.method === "tools/call") {
      const answer = await call(message.params?.name, message.params?.arguments ?? {});
      send({
        jsonrpc: "2.0",
        id: message.id,
        result: {
          content: [{ type: "text", text: JSON.stringify(answer) }],
          isError: answer.ok === false,
        },
      });
    } else if (message.id !== undefined) {
      send({ jsonrpc: "2.0", id: message.id, result: {} });
    }
  }
});
