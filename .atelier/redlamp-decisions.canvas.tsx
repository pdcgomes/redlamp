import { Badge, Button, Checkbox, Form, Link, Panel, Radio, Row, Section, Stack, Table, Text, TextArea, useForm } from 'atelier';

export const meta = { title: 'Redlamp decisions' };

// A new round of questions gets a new name, so it starts blank.
const round = '2026-12-31-b';
const issue = (n: number) => `https://github.com/pdcgomes/redlamp/issues/${n}`;

const work = [
  { name: 'review557', label: 'Review #557, the Masking tool in three panels', hint: 'A contributor is waiting on it. You get my findings; nothing is posted on the pull request.' },
  { name: 'macPrep', label: 'Prepare the build Mac session', hint: 'A checklist for each fix, a plan to measure memory for #565, and draft 0.3.6 release notes.' },
  { name: 'lensResearch', label: 'Research Canon and Nikon lens corrections', hint: 'How their raw files store the data, and what reading it would take. It is on the roadmap now.' },
  { name: 'denoiseStage', label: 'Start building AI Denoise', hint: 'The first three of its twelve steps: splitting the raw stages, the edit and the model format. None depends on which model goes first. Goes on its own branch, to compile on the Mac later.' },
];

const decisions = [
  {
    name: 'iCloudFilter', title: 'Should sort and filter work in iCloud Drive folders?', links: [570],
    why: 'The likely cause of #570: Redlamp never indexes iCloud Drive, as reading every photo would download it, so sort and filter do nothing there. My fix so far only makes the filter bar say so. A simple version could sort by name, date, size and rating, and filter by flag, stars, label and edited, but not by camera, lens or capture time.',
    options: [
      { value: 'after-036', label: 'Yes, the simple version, after 0.3.6 (recommended)' },
      { value: 'in-036', label: 'Yes, and 0.3.6 waits for it' },
      { value: 'message-only', label: 'No, the message is enough' },
    ],
  },
  {
    name: 'ciChange', title: 'Should the CI changes go to main with the 0.3.6 fixes?', links: [],
    why: 'On the branch claude/ci-dependable: sample downloads retry, they are kept even when a run fails, and the build job gets 120 minutes. It takes 75 to 88 when it passes and was cut off at 90 twice.',
    options: [
      { value: 'apply', label: 'Yes (recommended)' },
      { value: 'not-now', label: 'Not now' },
    ],
  },
  {
    name: 'denoiseModel', title: "What should AI Denoise's first model be? (DEC-108)", links: [518],
    why: 'The comparison is below the options.',
    options: [
      { value: 'own-plus-autoshade', label: "Train Redlamp's own, and offer AutoShade first only if a lawyer clears it (recommended)" },
      { value: 'own-only', label: "Train Redlamp's own only; 0.4.0 waits for it or ships without AI Denoise" },
      { value: 'autoshade-only', label: 'AutoShade only, if a lawyer clears it; no training for now' },
    ],
  },
];

const models = [
  { model: 'Redlamp today', score: 31.0, xtrans: 'Yes', ship: 'Yes' },
  { model: 'AutoShade v2', score: 34.5, xtrans: 'No', ship: 'Ask lawyer' },
  { model: 'Buades 2026', score: 34.8, xtrans: 'No', ship: 'No licence' },
  { model: 'RawForge', score: 34.3, xtrans: 'No', ship: 'No licence' },
  { model: 'Starfish', score: 33.5, xtrans: 'Yes', ship: 'No, data' },
  { model: "Redlamp's own", score: 35.0, xtrans: 'Yes', ship: 'Yes' },
];

function DenoiseComparison() {
  return (
    <Stack>
      <Text>No open model is clear to ship today. AutoShade comes closest: it's nearly the best on real noise and the best on small text, and its own licence allows it. But it learned from photos under a share-alike licence, and whether that reaches the model is a question for a lawyer (DEC-03).</Text>
      <Table
        columns={[
          { key: 'model', label: 'Model' },
          { key: 'score', label: 'dB', align: 'right', render: (r) => r.model === "Redlamp's own" ? 'aim 35' : r.score.toFixed(1) },
          { key: 'xtrans', label: 'X-Trans' },
          { key: 'ship', label: 'Ship it?' },
        ]}
        rows={models}
      />
      <Text tone="muted" size="sm">dB is the score: higher is cleaner. Measured on 1 November on seven real high-ISO Bayer photos; RawForge had trained on those photos, so its score is flattered. Redlamp's own isn't trained yet; the aim is 34.5 to 35. Starfish learned from photos for academic research only. Licences are as read that day; I couldn't check them again today.</Text>
      <Text>Training our own is the only route that covers Fujifilm's X-Trans and is clearly ours to ship. The repo's estimate is 13 to 17 engineer-weeks, plus US$5,000 to 20,000 for the training itself. The capture programme's budget (DEC-12) is still for you to approve.</Text>
      <Text>Most of the work doesn't wait for this choice: eleven of the twelve steps are the same for any model.</Text>
      <Link href="https://github.com/pdcgomes/redlamp/blob/main/docs/research/notes/DN-17-open-raw-denoisers.md">The full measurements</Link>
    </Stack>
  );
}

const settled = [
  'Crop tool: its drags become one undo step when you leave it. Written on fix/0.3.6-reports.',
  'The unreported crop bug: fixed on the same branch.',
  'Canon and Nikon lens corrections: on the roadmap.',
  "#516: if AI masks are still out of place, 0.3.6 waits for the fix.",
];

export default function Decisions() {
  const form = useForm(round);
  const all = work.every((w) => form.values[w.name] === true);
  return (
    <Stack>
      <Panel title="Redlamp decisions" info="31 December, second round">
        <Text>Tick what you want done now, answer what you can, then press Send at the bottom. I start on what you ticked. Anything left blank stays open.</Text>
      </Panel>
      <Form name={round} submitLabel="Send to Claude">
        <Panel title="Do now">
          <Stack>
            <Text tone="muted">Code goes on branches and writing stays in drafts. Nothing is merged or posted.</Text>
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
              {d.name === 'denoiseModel' ? <DenoiseComparison /> : null}
            </Stack>
          </Panel>
        ))}
        <Panel title="Anything else">
          <TextArea name="note" label="Note" rows={3} placeholder="Changes, conditions or other work" />
        </Panel>
      </Form>
      <Section title="Settled in the first round" count={settled.length} open={false}>
        <Stack>{settled.map((t) => <Text key={t} tone="muted">{t}</Text>)}</Stack>
      </Section>
    </Stack>
  );
}
