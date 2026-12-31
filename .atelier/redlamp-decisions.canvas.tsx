import { Badge, Button, Checkbox, Form, Link, Panel, Radio, Row, Section, Stack, Text, TextArea, useForm } from 'atelier';

export const meta = { title: 'Redlamp decisions' };

// A new round of questions gets a new name, so it starts blank.
const round = '2026-12-31-f';
const issue = (n: number) => `https://github.com/pdcgomes/redlamp/issues/${n}`;

const work = [
  { name: 'denoiseNext', label: 'Carry on with AI Denoise', hint: 'Steps 4 and 5: running a model over a photo in tiles. I would wait until the Mac has built steps 1 to 3, but they can be written before that.' },
  { name: 'review557', label: 'Review #557, the Masking tool in three panels', hint: 'A contributor is waiting on it. You get my findings; nothing is posted on the pull request.' },
];

const decisions: { name: string; title: string; links: number[]; why: string; options: { value: string; label: string }[] }[] = [];

const settled = [
  "AI Denoise: the first three steps are written, on their own branch, and wait for the Mac.",
  "AutoShade: ask RawNIND's authors first, and build meanwhile. The letter is drafted for you to send.",
  "CI's sample photos: kept on GitHub, copied from the build Mac.",
  'Nikon Z lens corrections first, Canon in a later version. The Nikon code is written, on its own branch, and waits for the Mac.',
  "AI Denoise uses an existing model. Training Redlamp's own waits for funding or community support.",
  'Sort and filter in iCloud Drive: the simple version, after 0.3.6. It is written, on its own branch, and waits for the Mac.',
  'The CI changes go to main with the 0.3.6 fixes. They are on that branch now.',
  'Undoing a crop: one step once you leave the Crop tool.',
  "#516: if AI masks are still out of place, 0.3.6 waits for the fix.",
];

export default function Decisions() {
  const form = useForm(round);
  const all = work.every((w) => form.values[w.name] === true);
  return (
    <Stack>
      <Panel title="Redlamp decisions" info="31 December, no open questions">
        <Text>No questions are open. Two jobs can start whenever you like: tick what you want done now, then press Send at the bottom.</Text>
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
