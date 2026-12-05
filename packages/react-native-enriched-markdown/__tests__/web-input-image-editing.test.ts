/**
 * @jest-environment jsdom
 */
// Budops fork: editing around block images in the web input - the rules of
// `ImageEdits` as the host applies them to keys, typing, paste, commands and
// clicks, with the real md4c parser.
import { InputHost } from '../src/web/input/editing/InputHost';

const IMG = '￼';

interface Harness {
  host: InputHost;
  root: HTMLElement;
  pressed: jest.Mock;
  markdown: () => string;
  key: (inputType: string, data?: string) => void;
}

async function load(markdown: string): Promise<Harness> {
  const root = document.createElement('div');
  root.tabIndex = 0;
  document.body.appendChild(root);
  const pressed = jest.fn();
  const host = new InputHost(root, { onPressImage: pressed });
  await host.setValue(markdown);
  root.focus();
  return {
    host,
    root,
    pressed,
    markdown: () => host.getMarkdown(),
    key: (inputType, data) => {
      root.dispatchEvent(
        new InputEvent('beforeinput', {
          inputType,
          data: data ?? null,
          bubbles: true,
          cancelable: true,
        })
      );
    },
  };
}

function caret(h: Harness, at: number): void {
  h.host.setSelection(at, at);
}

afterEach(() => {
  document.body.replaceChildren();
});

describe('loading and drawing', () => {
  it('draws an image line and gives the same Markdown back', async () => {
    const h = await load('a\n![Zbrojenie](budops-photo:x)\nb');
    expect(h.host.value).toBe(`a\n${IMG}\nb`);
    expect(h.markdown()).toBe('a\n![Zbrojenie](budops-photo:x)\nb');
    const image = h.root.querySelector<HTMLElement>('.enrm-image');
    expect(image?.dataset.url).toBe('budops-photo:x');
    expect(image?.getAttribute('contenteditable')).toBe('false');
    expect(image?.parentElement?.dataset.caption).toBe('Zbrojenie');
  });

  it('shows the source, its status and hides listed captions', async () => {
    const h = await load('![Zdjęcie](budops-photo:x)\n![](budops-photo:y)');
    h.host.setImageOptions(
      {
        'budops-photo:x': { uri: 'blob:local', label: 'Wysyłanie zdjęcia…' },
        'budops-photo:y': { label: 'Zdjęcie w koszu' },
      },
      ['Zdjęcie']
    );
    const [x, y] = h.root.querySelectorAll<HTMLElement>('.enrm-image');
    expect(x!.querySelector('img')?.getAttribute('src')).toBe('blob:local');
    expect(x!.dataset.label).toBe('Wysyłanie zdjęcia…');
    expect(x!.parentElement?.dataset.caption).toBeUndefined();
    expect(y!.querySelector('img')).toBeNull();
    expect(y!.dataset.state).toBe('placeholder');
    expect(y!.getAttribute('aria-label')).toBe('Zdjęcie w koszu');
  });
});

describe('cards', () => {
  it('draws an image with a card source as a link card, keeping its Markdown', async () => {
    const h = await load('Taka fuga\n![](https://www.instagram.com/reel/abc/)\n![Mój opis](https://pin.it/x)');
    h.host.setImageOptions(
      {
        'https://www.instagram.com/reel/abc/': {
          uri: 'https://storage.test/t.jpg',
          label: 'nie dla karty',
          card: { title: 'DOM W OLIWNIKACH 5', subtitle: 'instagram.com' },
        },
        'https://pin.it/x': { card: { title: 'Mój opis', subtitle: 'pin.it' } },
      },
      []
    );
    const [reel, pin] = h.root.querySelectorAll<HTMLElement>('.enrm-image');
    expect(reel!.dataset.card).toBe('');
    expect(reel!.dataset.cardTitle).toBe('DOM W OLIWNIKACH 5');
    expect(reel!.dataset.cardSubtitle).toBe('instagram.com');
    expect(reel!.dataset.label).toBeUndefined();
    expect(reel!.querySelector('img')?.getAttribute('src')).toBe('https://storage.test/t.jpg');
    expect(reel!.getAttribute('aria-label')).toBe('DOM W OLIWNIKACH 5, instagram.com');
    expect(pin!.parentElement?.dataset.caption).toBeUndefined();
    expect(pin!.querySelector('img')).toBeNull();
    expect(h.markdown()).toBe('Taka fuga\n![](https://www.instagram.com/reel/abc/)\n![Mój opis](https://pin.it/x)');
  });
});

describe('insertImage', () => {
  it('puts the image on its own line with the caret on the line under it', async () => {
    const h = await load('abc');
    caret(h, 3);
    h.host.insertImage('budops-photo:x', 'Zdjęcie');
    expect(h.host.value).toBe(`abc\n${IMG}\n`);
    expect(h.markdown()).toBe('abc\n![Zdjęcie](budops-photo:x)\n');
    h.key('insertText', 'Po:');
    expect(h.markdown()).toBe('abc\n![Zdjęcie](budops-photo:x)\nPo:');
  });

  it('splits a line and keeps undo to one step', async () => {
    const h = await load('abcd');
    caret(h, 2);
    h.host.insertImage('u', 'A');
    expect(h.host.value).toBe(`ab\n${IMG}\ncd`);
    h.host.undo();
    expect(h.markdown()).toBe('abcd');
  });

  it('changes the caption of a selected image', async () => {
    const h = await load('![Zdjęcie](u)');
    h.host.setSelection(0, 1);
    h.host.insertImage('u', 'Zbrojenie przed wylaniem');
    expect(h.markdown()).toBe('![Zbrojenie przed wylaniem](u)');
    h.host.undo();
    expect(h.markdown()).toBe('![Zdjęcie](u)');
  });
});

describe('removeImage', () => {
  it('deletes the selected image with its line, undoably', async () => {
    const h = await load('a\n![X](u)\nb');
    h.host.setSelection(2, 3);
    h.host.removeImage();
    expect(h.markdown()).toBe('a\nb');
    h.host.undo();
    expect(h.markdown()).toBe('a\n![X](u)\nb');
    h.host.setSelection(0, 1);
    h.host.removeImage();
    expect(h.markdown()).toBe('a\n![X](u)\nb');
  });
});

describe('Backspace and Delete', () => {
  it('selects the image first, then deletes it with its line, and undo brings it back', async () => {
    const h = await load('a\n![X](u)\nb');
    caret(h, 3);
    h.key('deleteContentBackward');
    expect(h.host.value).toBe(`a\n${IMG}\nb`);
    h.key('deleteContentBackward');
    expect(h.markdown()).toBe('a\nb');
    h.host.undo();
    expect(h.markdown()).toBe('a\n![X](u)\nb');
  });

  it('selects the image from the start of the line under it', async () => {
    const h = await load('a\n![X](u)\nb');
    caret(h, 4);
    h.key('deleteContentBackward');
    expect(h.markdown()).toBe('a\n![X](u)\nb');
    h.key('deleteContentBackward');
    expect(h.markdown()).toBe('a\nb');
  });

  it('steps to the line above instead of joining it, or drops an empty line', async () => {
    const h = await load('a\n![X](u)');
    caret(h, 2);
    h.key('deleteContentBackward');
    expect(h.markdown()).toBe('a\n![X](u)');
    h.key('insertText', 'b');
    expect(h.markdown()).toBe('ab\n![X](u)');

    const e = await load('a\n\n![X](u)');
    caret(e, 3);
    e.key('deleteContentBackward');
    expect(e.markdown()).toBe('a\n![X](u)');
  });

  it('selects with Delete from in front of the image or the end of the line above', async () => {
    const h = await load('a\n![X](u)\nb');
    caret(h, 1);
    h.key('deleteContentForward');
    expect(h.markdown()).toBe('a\n![X](u)\nb');
    h.key('deleteContentForward');
    expect(h.markdown()).toBe('a\nb');
  });
});

describe('typing next to an image', () => {
  it('moves text typed after or before the image to a line of its own', async () => {
    const h = await load('a\n![X](u)\nb');
    caret(h, 3);
    h.key('insertText', 'z');
    expect(h.markdown()).toBe('a\n![X](u)\nz\nb');

    const g = await load('a\n![X](u)\nb');
    caret(g, 2);
    g.key('insertText', 'z');
    expect(g.markdown()).toBe('a\nz\n![X](u)\nb');
    g.key('insertText', 'y');
    expect(g.markdown()).toBe('a\nzy\n![X](u)\nb');
  });

  it('opens a line above or below with Enter', async () => {
    const h = await load('![X](u)');
    caret(h, 1);
    h.key('insertParagraph');
    expect(h.host.value).toBe(`${IMG}\n`);
    caret(h, 0);
    h.key('insertParagraph');
    h.key('insertText', 'Przed');
    expect(h.markdown()).toBe('Przed\n![X](u)\n');
  });

  it('keeps pasted images on their own lines', async () => {
    const h = await load('abc');
    caret(h, 1);
    await h.host.insertText('![Y](v)');
    expect(h.host.value).toBe(`a\n${IMG}\nbc`);
    expect(h.markdown()).toBe('a\n![Y](v)\nbc');
  });

  it('ignores a pasted U+FFFC that is not an image', async () => {
    const h = await load('ab');
    caret(h, 1);
    await h.host.insertText(`x${IMG}y`);
    expect(h.markdown()).toBe('axyb');
  });

  it('leaves an image line out of list and heading toggles', async () => {
    const h = await load('a\n![X](u)\nb');
    h.host.setSelection(0, h.host.value.length);
    h.host.toggleUnorderedList();
    expect(h.markdown()).toBe('- a\n![X](u)\n- b');
    h.host.toggleHeading(2);
    expect(h.markdown()).toBe('## a\n![X](u)\n## b');
  });

  it('writes no style around an image', async () => {
    const h = await load('a\n![X](u)\nb');
    h.host.setSelection(0, h.host.value.length);
    h.host.toggleBold();
    expect(h.markdown()).toBe('**a**\n![X](u)\n**b**');
  });
});

describe('pressing an image', () => {
  it('selects the image on click and reports it', async () => {
    const h = await load('a\n![X](u)');
    h.root
      .querySelector('.enrm-image')!
      .dispatchEvent(new MouseEvent('click', { bubbles: true }));
    expect(h.pressed).toHaveBeenCalledWith({ url: 'u', alt: 'X', start: 2 });
    expect(
      h.root.querySelector('.enrm-image')!.hasAttribute('data-selected')
    ).toBe(true);
  });

  it('reports Enter on a selected image instead of replacing it', async () => {
    const h = await load('![X](u)');
    h.host.setSelection(0, 1);
    h.key('insertParagraph');
    expect(h.pressed).toHaveBeenCalledTimes(1);
    expect(h.markdown()).toBe('![X](u)');
  });
});
