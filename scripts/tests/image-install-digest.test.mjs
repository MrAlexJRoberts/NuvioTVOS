import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import test from 'node:test';
import { verifyLayerDigest } from '../../tvosApp/NuvioTV/AIOInstaller/image-install.mjs';

const bytes = Buffer.from('layer bytes');
const hex = crypto.createHash('sha256').update(bytes).digest('hex');

test('a layer matching its manifest digest is verified', () => {
  assert.equal(verifyLayerDigest(`sha256:${hex}`, hex), true);
  assert.equal(verifyLayerDigest(`sha256:${hex.toUpperCase()}`, hex), true);
});

test('a layer that does not match is refused', () => {
  const other = crypto.createHash('sha256').update('something else').digest('hex');
  assert.throws(() => verifyLayerDigest(`sha256:${hex}`, other), /integrity check/);
  assert.throws(() => verifyLayerDigest(`sha256:${hex}`, ''), /integrity check/);
});

test('a digest that is not SHA-256 is reported as unverified, not passed', () => {
  assert.equal(verifyLayerDigest('sha512:abc', hex), false);
  assert.equal(verifyLayerDigest(undefined, hex), false);
});
