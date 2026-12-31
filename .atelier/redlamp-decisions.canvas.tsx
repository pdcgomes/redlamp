import { Badge, Button, Checkbox, Form, Link, Panel, Radio, Row, Section, Stack, Text, TextArea, useForm } from 'atelier';

export const meta = { title: 'Redlamp decisions' };

// A new round of questions gets a new name, so it starts blank.
const round = '2026-12-31-c';
const issue = (n: number) => `https://github.com/pdcgomes/redlamp/issues/${n}`;

const work = [
  { name: 'rawnindLetter', label: "Draft a letter to RawNIND's authors", hint: "It asks whether an app may offer a model trained on their photos. It costs nothing, and you send it." },
  { name: 'denoiseStage', label: 'Start building AI Denoise', hint: 'The first three of its twelve steps, on their own branch. They are the same whichever model is used.' },
  { name: 'nikon', label: "Start on Nikon's lens corrections", hint: "The code that reads them, on its own branch. Checking it against real photos waits for the Mac." },
  { name: 'iCloudSimple', label: 'Start on sort and filter for iCloud Drive', hint: 'The simple version you chose, on its own branch, to go in after 0.3.6.' },
  { name: 'review557', label: 'Review #557, the Masking tool in three panels', hint: 'A contributor is waiting on it. You get my findings; nothing is posted on the pull request.' },
];

const decisions = [
  {
    name: 'autoshadeLicence', title: 'What must happen before AutoShade ships as AI Denoise?', links: [518],
    why: "AutoShade is the only existing model that measured well and whose own licence lets you ship it. The doubt is its training photos, RawNIND, which are share-alike. The repo's rule for other models is to follow the model's own licence (DEC-24), but it left this case to a lawyer (DEC-03). AutoShade doesn't work on Fujifilm's X-Trans cameras, so those wouldn't get AI Denoise at first.",
    options: [
      { value: 'ask-authors', label: "Ask RawNIND's authors, and build meanwhile (recommended)" },
      { value: 'follow-licence', label: "Follow AutoShade's own licence and accept the doubt" },
      { value: 'lawyer', label: 'Wait for a lawyer' },
    ],
  },
  {
    name: 'fixtureMirror', title: "Should CI's sample photos be kept on GitHub?", links: [],
    why: 'CI on main failed again at its first download: raw.pixls.us did not answer, as in the run before. My retries only help with a short interruption. The build Mac should have the same files. They are public domain (CC0), about 1.2 GB for the largest set, and I would attach them to a release in the Redlamp repository.',
    options: [
      { value: 'mirror', label: 'Yes, copy them from the Mac tomorrow (recommended)' },
      { value: 'wait', label: 'No, wait for raw.pixls.us to answer again' },
    ],
  },
  {
    name: 'lensProcess', title: 'How should Canon and Nikon lens corrections arrive?', links: [558, 576],
    why: "Nikon Z files are well described and ready to build. Canon's R cameras are harder: some of the format is still unknown. Photos already edited keep their look until you update them, which needs a new process version each time this ships.",
    options: [
      { value: 'nikon-first', label: 'Nikon Z first, Canon in a later version (recommended)' },
      { value: 'together', label: 'Both together, in one process version' },
      { value: 'later', label: 'Neither for now' },
    ],
  },
];

const settled = [
  "AI Denoise uses an existing model. Training Redlamp's own waits for funding or community support.",
  'Sort and filter in iCloud Drive: the simple version, after 0.3.6.',
  'The CI changes go to main with the 0.3.6 fixes. They are on that branch now.',
  'Undoing a crop: one step once you leave the Crop tool.',
  "#516: if AI masks are still out of place, 0.3.6 waits for the fix.",
];

export default function Decisions() {
  const form = useForm(round);
  const all = work.every((w) => form.values[w.name] === true);
  return (
    <Stack>
      <Panel title="Redlamp decisions" info="31 December, third round">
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
            </Stack>
          </Panel>
        ))}
        <Panel title="Anything else">
          <TextArea name="note" label="Note" rows={3} placeholder="Changes, conditions or other work" />
        </Panel>
      </Form>
      <Section title="Settled so far" count={settled.length} open={false}>
        <Stack>{settled.map((t) => <Text key={t} tone="muted">{t}</Text>)}</Stack>
      </Section>
    </Stack>
  );
}
