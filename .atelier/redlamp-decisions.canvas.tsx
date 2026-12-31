import { Badge, Button, Checkbox, Form, Link, Panel, Radio, Row, Stack, Text, TextArea, useForm } from 'atelier';

export const meta = { title: 'Redlamp decisions' };

// A new round of questions gets a new name, so it starts blank.
const round = '2026-12-31';
const issue = (n: number) => `https://github.com/pdcgomes/redlamp/issues/${n}`;

const work = [
  { name: 'review557', label: 'Review #557, the Masking tool in three panels', hint: 'A contributor is waiting on it. You get my findings; nothing is posted on the pull request.' },
  { name: 'fix570', label: 'Fix #570, sort and filter doing nothing', hint: 'Filters are ignored in folders listed from disk. Goes on the fixes branch.' },
  { name: 'fixCropUndo', label: 'Fix an unreported crop bug', hint: 'Undo a crop, change the angle, and the undone crop comes back.' },
  { name: 'ciLimit', label: 'Get CI on main dependable', hint: "Today's run failed before testing anything: a sample photo download timed out and one job got no machine. I re-run it, then propose changes for that and the 90-minute limit." },
  { name: 'macPrep', label: 'Prepare the build Mac session', hint: 'A checklist for each fix, a plan to measure memory for #565, and draft 0.3.6 release notes.' },
  { name: 'denoiseCompare', label: 'Compare the options for the AI Denoise model', hint: 'One page with a recommendation, to help with the second decision below.' },
  { name: 'lensResearch', label: 'Research Canon and Nikon lens corrections', hint: 'How their raw files store the data, and what reading it would take.' },
];

const decisions = [
  {
    name: 'cropUndo', title: 'When you leave the Crop tool, should its drags become one undo step?', links: [566],
    why: 'Today every drag is its own step, so undoing a crop takes many.',
    options: [
      { value: 'one-step', label: 'Yes, one step once you leave the tool (recommended)' },
      { value: 'keep', label: 'No, keep a step for each drag' },
    ],
  },
  {
    name: 'denoiseModel', title: "What should AI Denoise's first model be? (DEC-108)", links: [],
    why: "This affects 0.4.0's date the most.",
    options: [
      { value: 'compare-first', label: 'Show me the comparison first (recommended)' },
      { value: 'open-model', label: 'Start with an open model, if its licence allows' },
      { value: 'own-model', label: "Train Redlamp's own" },
    ],
  },
  {
    name: 'lensRoadmap', title: 'Should Canon and Nikon built-in lens corrections go on the roadmap?', links: [558, 576],
    why: 'Two reports ask for them. Redlamp does not read them today.',
    options: [
      { value: 'add', label: 'Yes, add them (recommended)' },
      { value: 'not-now', label: 'Not now' },
    ],
  },
  {
    name: 'hold516', title: 'If AI masks are still out of place on lens-corrected photos, should 0.3.6 wait?', links: [516],
    why: 'Only matters if the check on the build Mac shows the bug is still there.',
    options: [
      { value: 'hold', label: 'Yes, fix it before 0.3.6 ships (recommended)' },
      { value: 'follow-up', label: 'No, ship and fix it in the next release' },
    ],
  },
];

export default function Decisions() {
  const form = useForm(round);
  const all = work.every((w) => form.values[w.name] === true);
  return (
    <Stack>
      <Panel title="Redlamp decisions" info="31 December">
        <Text>Tick what you want done now, answer what you can, then press Send at the bottom. I start on what you ticked. Anything left blank stays open.</Text>
      </Panel>
      <Form name={round} submitLabel="Send to Claude">
        <Panel title="Do now">
          <Stack>
            <Text tone="muted">Code goes on branches and writing stays in drafts. Nothing is merged or posted. None of it needs the build Mac to start.</Text>
            <Row>
              <Button size="sm" variant="outline" onClick={() => work.forEach((w) => form.set(w.name, !all))}>{all ? 'Untick all' : 'Tick all'}</Button>
            </Row>
            {work.map((w) => (
              <Stack key={w.name} gap={2}>
                <Checkbox name={w.name} label={w.label} />
                <Text tone="muted" size="sm">{w.hint}</Text>
              </Stack>
            ))}
          </Stack>
        </Panel>
        {decisions.map((d) => (
          <Panel key={d.name} title="Decide" tone="warning">
            <Stack>
              <Text weight="bold">{d.title}</Text>
              <Row>
                <Text tone="muted">{d.why}</Text>
                {d.links.map((n) => <Link key={n} href={issue(n)}>{`#${n}`}</Link>)}
                {form.values[d.name] ? <Badge tone="success">answered</Badge> : null}
              </Row>
              <Radio name={d.name} options={d.options} vertical />
            </Stack>
          </Panel>
        ))}
        <Panel title="Anything else">
          <TextArea name="note" label="Note" rows={3} placeholder="Changes, conditions or other work" />
        </Panel>
      </Form>
    </Stack>
  );
}
