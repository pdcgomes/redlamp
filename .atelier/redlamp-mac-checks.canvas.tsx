import { Form, Link, Panel, Radio, Row, Stack, Text, TextArea } from 'atelier';

export const meta = { title: 'Redlamp 0.3.6 on the Mac' };

const issue = (n: number) => `https://github.com/pdcgomes/redlamp/issues/${n}`;
const options = [
  { value: 'works', label: 'Works' },
  { value: 'broken', label: "Doesn't work" },
  { value: 'skipped', label: "Couldn't try it" },
];

const checks = [
  { name: 'cropCustom', title: 'Custom crop is free again', links: [568, 578], steps: 'In the Crop tool choose 1 × 1, then Custom, and drag a corner.', expect: 'The shape changes freely. Choosing 1 × 1 again locks it.' },
  { name: 'cropUndo', title: 'One undo takes back a crop', links: [566], steps: 'In the Crop tool drag three different handles, leave the tool, then press ⌘Z once.', expect: 'The photo is as it was before you cropped.' },
  { name: 'cropAngle', title: 'An undone crop stays undone', links: [], steps: 'Crop a photo, press ⌘Z while still in the tool, then change the angle.', expect: 'Only the angle changes. The old crop does not come back.' },
  { name: 'canvasButtons', title: "The zoom buttons don't click through", links: [577], steps: 'Click Fit, Fill, 1:1 and 2:1, and the gaps between them.', expect: 'The buttons work, and the photo behind never zooms from a click in a gap.' },
  { name: 'gridCopy', title: 'Copy and paste settings in the grid', links: [567], steps: 'In the Library, select an edited photo without opening it and choose Copy Settings. Select two others and choose Paste.', expect: 'Both get the edit, and none of them opens.' },
  { name: 'mixedStack', title: 'A focus stack of mixed sizes', links: [537], steps: 'Select two photos of different sizes and choose Merge to Focus Stack.', expect: 'A message says the frames must be the same size. Redlamp keeps running.' },
  { name: 'hugePhoto', title: 'A photo too large to open', links: [573], steps: 'Open the very large test photo I will put on the Mac.', expect: 'A message gives its size and the limit. Redlamp keeps running.' },
  { name: 'iCloudNote', title: 'The filter bar in iCloud Drive', links: [570], steps: 'Open a folder of photos in iCloud Drive and change the sort or set a filter.', expect: 'The bar says Redlamp can\'t sort or filter folders in iCloud Drive.' },
  { name: 'maskOffset', title: 'AI masks on a lens-corrected photo', links: [516], steps: 'Make a Subject mask in 0.3.5, open the photo in the new version, choose Update AI Masks, then make a new Subject mask beside it.', expect: 'Both sit on the subject. If either is off, 0.3.6 waits.' },
  { name: 'networkFolder', title: 'A network folder while it indexes', links: [572], steps: 'Only if you have a network drive: add a large folder on it and keep working in Develop.', expect: 'Redlamp stays responsive.' },
];

export default function MacChecks() {
  return (
    <Stack>
      <Panel title="Redlamp 0.3.6 on the Mac" info="1 January">
        <Text>First I build the fixes and run the tests on the build Mac. Once I say the app is ready, try these, then press Send at the bottom. You can leave any blank.</Text>
      </Panel>
      <Form name="mac-checks-0.3.6" submitLabel="Send to Claude">
        {checks.map((c, i) => (
          <Panel key={c.name} title={`${i + 1} of ${checks.length}`}>
            <Stack>
              <Row>
                <Text weight="bold">{c.title}</Text>
                {c.links.map((n) => <Link key={n} href={issue(n)}>{`#${n}`}</Link>)}
              </Row>
              <Text>{c.steps}</Text>
              <Text tone="muted">{c.expect}</Text>
              <Radio name={c.name} options={options} />
            </Stack>
          </Panel>
        ))}
        <Panel title="What you saw">
          <TextArea name="note" label="Note" rows={4} placeholder="What went wrong, and on which photo" />
        </Panel>
      </Form>
    </Stack>
  );
}
