// Budops fork: block images in the web input - a line holding only
// `![alt](url)` becomes one U+FFFC with an `image` block, and goes back out as
// the same line. Runs the real md4c (WASM) parser.
import { parseToPlainTextAndRanges } from '../src/web/input/formatting/InputParser';
import {
  imageMarkdown,
  serialize,
} from '../src/web/input/formatting/MarkdownSerializer';
import { createFormattingRange } from '../src/web/input/model/inlineStyles';

const IMG = '￼';

async function roundTrip(markdown: string): Promise<string> {
  const parsed = await parseToPlainTextAndRanges(markdown);
  return serialize(
    parsed.plainText,
    parsed.formattingRanges,
    parsed.blockRanges
  );
}

describe('parsing block images', () => {
  it('turns an image alone in its paragraph into one character and a block', async () => {
    const parsed = await parseToPlainTextAndRanges(
      '![Zdjęcie](budops-photo:a1)'
    );
    expect(parsed.plainText).toBe(IMG);
    expect(parsed.blockRanges).toEqual([
      {
        type: 'image',
        start: 0,
        end: 1,
        level: 0,
        ordinal: 1,
        image: { url: 'budops-photo:a1', alt: 'Zdjęcie' },
      },
    ]);
    expect(parsed.formattingRanges).toEqual([]);
  });

  it('finds an image on its own line between lines of text in one paragraph', async () => {
    const parsed = await parseToPlainTextAndRanges(
      'Przed betonowaniem:\n![Zbrojenie](budops-photo:a1)\nPo:'
    );
    expect(parsed.plainText).toBe(`Przed betonowaniem:\n${IMG}\nPo:`);
    const image = parsed.blockRanges.find((b) => b.type === 'image');
    expect(image).toMatchObject({
      start: 20,
      end: 21,
      image: { url: 'budops-photo:a1', alt: 'Zbrojenie' },
    });
  });

  it('keeps images in a row, first and last lines, and blank lines', async () => {
    const markdown =
      '![A](budops-photo:a)\n![B](budops-photo:b)\n\ntekst\n\n![C](budops-photo:c)';
    const parsed = await parseToPlainTextAndRanges(markdown);
    expect(parsed.plainText).toBe(`${IMG}\n${IMG}\n\ntekst\n\n${IMG}`);
    expect(
      parsed.blockRanges
        .filter((b) => b.type === 'image')
        .map((b) => [b.start, b.image?.alt])
    ).toEqual([
      [0, 'A'],
      [2, 'B'],
      [12, 'C'],
    ]);
  });

  it('leaves an image inside a sentence, a list item or a heading as before', async () => {
    for (const markdown of [
      'Zobacz ![A](budops-photo:a) tutaj',
      '- ![A](budops-photo:a)',
      '# ![A](budops-photo:a)',
      '**![A](budops-photo:a)**',
      '![A](budops-photo:a "tytuł")',
    ]) {
      const parsed = await parseToPlainTextAndRanges(markdown);
      expect(parsed.plainText).not.toContain(IMG);
      expect(parsed.blockRanges.some((b) => b.type === 'image')).toBe(false);
    }
  });

  it('keeps an empty caption', async () => {
    const parsed = await parseToPlainTextAndRanges('![](budops-photo:a)');
    expect(parsed.blockRanges[0]?.image).toEqual({
      url: 'budops-photo:a',
      alt: '',
    });
  });
});

describe('serializing block images', () => {
  it('writes the image back on its own line', async () => {
    for (const markdown of [
      '![Zdjęcie](budops-photo:a1)',
      'Przed betonowaniem:\n![Zbrojenie przed wylaniem](budops-photo:a1)\nPo:',
      '![A](budops-photo:a)\n![B](budops-photo:b)\n\ntekst\n\n![C](budops-photo:c)',
      '## Stan zero\n\n![](budops-photo:a)\n\n- punkt',
      '- punkt\n![A](budops-photo:a)\ntekst',
      '1. punkt\n![A](budops-photo:a)',
    ]) {
      expect(await roundTrip(markdown)).toBe(markdown);
    }
  });

  it('keeps one line, no brackets and an encoded url', () => {
    expect(imageMarkdown({ url: 'file:///a b(1).jpg', alt: 'a [b]\nc' })).toBe(
      '![a  b  c](<file:///a b(1).jpg>)'
    );
  });

  it('writes no style delimiters around an image', () => {
    const text = `a\n${IMG}\nb`;
    const markdown = serialize(
      text,
      [createFormattingRange('strong', 0, text.length)],
      [
        {
          type: 'image',
          start: 2,
          end: 3,
          level: 0,
          ordinal: 1,
          image: { url: 'u', alt: 'x' },
        },
      ]
    );
    expect(markdown).toBe('**a**\n![x](u)\n**b**');
  });

  it('drops a U+FFFC no image block claims', () => {
    expect(serialize(`a${IMG}b`, [], [])).toBe('ab');
  });
});
