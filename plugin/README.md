# Odin Remastered bridge

Streams sessions and transcripts to the Remastered native UI of Pi Roam Remastered, and synchronizes navigation routes, titlebar hit-testing regions, and single-use stream tickets with the embedded Odin view. In an ordinary browser tab (where `globalThis.__piOdinHost` is absent), the web facet performs no work and renders nothing.

## Develop

```sh
npm install --ignore-scripts
npm run format
npm run check
```
