/** Bounded ISO-BMFF validation. Accept one AAC audio track, never trust client duration. */
export function liveVoiceAudio(base64: string, declaredMs: number): { audio: Buffer; durationMs: number } | null {
  if (!Number.isInteger(declaredMs) || declaredMs < 250 || declaredMs > 15_000) return null;
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(base64) || base64.length % 4 !== 0) return null;
  const audio = Buffer.from(base64, "base64");
  if (audio.length < 64 || audio.length > 160_000 || audio.toString("base64") !== base64) return null;
  type Box = { type: string; start: number; end: number };
  function boxes(start: number, end: number): Box[] {
    const result: Box[] = [];
    while (start < end) {
      if (end - start < 8 || result.length > 256) throw new Error("box");
      let length = audio.readUInt32BE(start);
      let header = 8;
      if (length === 1) { if (end - start < 16) throw new Error("box"); length = Number(audio.readBigUInt64BE(start + 8)); header = 16; }
      if (length === 0) length = end - start;
      if (!Number.isSafeInteger(length) || length < header || start + length > end) throw new Error("box");
      result.push({ type: audio.toString("ascii", start + 4, start + 8), start: start + header, end: start + length });
      start += length;
    }
    return result;
  }
  try {
    const root = boxes(0, audio.length);
    if (!root.some(b => b.type === "ftyp") || !root.some(b => b.type === "mdat" && b.end > b.start)) return null;
    const moov = root.find(b => b.type === "moov"); if (!moov) return null;
    const tracks = boxes(moov.start, moov.end).filter(b => b.type === "trak");
    if (tracks.length !== 1) return null;
    const trackBoxes = boxes(tracks[0].start, tracks[0].end);
    const mdia = trackBoxes.find(b => b.type === "mdia"); if (!mdia) return null;
    const media = boxes(mdia.start, mdia.end);
    const header = media.find(b => b.type === "mdhd"), handler = media.find(b => b.type === "hdlr"), minf = media.find(b => b.type === "minf");
    if (!header || !handler || !minf || handler.end - handler.start < 12 || audio.toString("ascii", handler.start + 8, handler.start + 12) !== "soun") return null;
    const version = audio[header.start], scaleOffset = version === 0 ? 12 : version === 1 ? 20 : -1;
    if (scaleOffset < 0 || header.end - header.start < scaleOffset + (version === 0 ? 8 : 12)) return null;
    const scale = audio.readUInt32BE(header.start + scaleOffset);
    const duration = version === 0 ? audio.readUInt32BE(header.start + scaleOffset + 4) : Number(audio.readBigUInt64BE(header.start + scaleOffset + 4));
    const mediaDurationMs = duration / scale * 1000;
    if (!scale || !Number.isSafeInteger(duration) || !Number.isFinite(mediaDurationMs)) return null;
    const stbl = boxes(minf.start, minf.end).find(b => b.type === "stbl"); if (!stbl) return null;
    const sampleTables = boxes(stbl.start, stbl.end);
    const stsd = sampleTables.find(b => b.type === "stsd");
    if (!stsd || stsd.end - stsd.start < 16 || audio.readUInt32BE(stsd.start + 4) !== 1) return null;
    const samples = boxes(stsd.start + 8, stsd.end);
    if (samples.length !== 1 || samples[0].type !== "mp4a") return null;
    const sample = samples[0];
    if (sample.end - sample.start < 28 || audio.readUInt16BE(sample.start + 8) !== 0) return null;
    const esds = boxes(sample.start + 28, sample.end).find(b => b.type === "esds"); if (!esds || esds.end - esds.start < 6) return null;
    // Parse MPEG-4 descriptors, including variable-size lengths; never search bytes for a tag.
    function descriptor(offset: number, end: number) {
      if (offset >= end) throw new Error("descriptor");
      const tag = audio[offset++]; let size = 0, last = 0;
      for (let n = 0; n < 4; n++) { if (offset >= end) throw new Error("descriptor"); last = audio[offset++]; size = size * 128 + (last & 127); if (!(last & 128)) break; }
      if (last & 128 || offset + size > end) throw new Error("descriptor");
      return { tag, start: offset, end: offset + size };
    }
    const es = descriptor(esds.start + 4, esds.end); if (es.tag !== 3 || es.end - es.start < 3) return null;
    const flags = audio[es.start + 2]; let configOffset = es.start + 3;
    if (flags & 128) configOffset += 2;
    if (flags & 64) { if (configOffset >= es.end) return null; configOffset += 1 + audio[configOffset]; }
    if (flags & 32) configOffset += 2;
    const config = descriptor(configOffset, es.end);
    if (config.tag !== 4 || config.end - config.start < 13 || audio[config.start] !== 0x40 || audio[config.start + 1] >> 2 !== 5) return null;
    const asc = descriptor(config.start + 13, config.end);
    // Native clients use AAC-LC; reject other MPEG audio/object formats.
    if (asc.tag !== 5 || asc.end - asc.start < 2) return null;
    let bit = asc.start * 8;
    function readBits(count: number) {
      if (bit + count > asc.end * 8) throw new Error("aac_config");
      let value = 0;
      for (let n = 0; n < count; n++, bit++) value = value * 2 + ((audio[bit >> 3] >> (7 - bit % 8)) & 1);
      return value;
    }
    if (readBits(5) !== 2) return null;
    const frequencies = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];
    const frequencyIndex = readBits(4);
    const sampleRate = frequencyIndex === 15 ? readBits(24) : frequencies[frequencyIndex];
    // Version-zero sample entries cannot represent rates above 65535 Hz.
    if (!sampleRate || sampleRate < 7350 || sampleRate > 65535 || audio.readUInt32BE(sample.start + 24) / 65536 !== sampleRate) return null;
    if (!readBits(4)) return null; // Program-config-element channel layouts are outside the native upload format.
    const frameSamples = readBits(1) ? 960 : 1024;
    const frameMs = frameSamples / sampleRate * 1000;
    // AAC encoder priming and the final partial packet are not extra user recording.
    // Bound them by both codec frames and wall time, even if duration metadata is forged.
    const paddingMs = Math.min(4 * frameMs, 200);
    const tickMs = 1000 / scale;
    const stts = sampleTables.find(b => b.type === "stts"); if (!stts || stts.end - stts.start < 8) return null;
    const entries = audio.readUInt32BE(stts.start + 4);
    if (entries > 20_000 || stts.end - stts.start !== 8 + entries * 8) return null;
    let ticks = 0, sampleCount = 0;
    for (let n = 0; n < entries; n++) {
      const count = audio.readUInt32BE(stts.start + 8 + n * 8), delta = audio.readUInt32BE(stts.start + 12 + n * 8);
      if (!count || !delta || delta > Math.ceil(frameSamples * scale / sampleRate)) return null;
      sampleCount += count; ticks += count * delta;
      if (sampleCount > 20_000 || !Number.isSafeInteger(ticks)) return null;
    }
    const timelineMs = ticks / scale * 1000;
    const decodedFramesMs = sampleCount * frameMs;
    if (!sampleCount || decodedFramesMs > 15_000 + paddingMs || Math.abs(timelineMs - mediaDurationMs) > tickMs
      || timelineMs > decodedFramesMs + tickMs || decodedFramesMs - timelineMs > frameMs + tickMs) return null;
    let effectiveMs: number;
    const edits = trackBoxes.filter(b => b.type === "edts");
    if (edits.length) {
      if (edits.length !== 1) return null;
      const lists = boxes(edits[0].start, edits[0].end).filter(b => b.type === "elst");
      if (lists.length !== 1) return null;
      const list = lists[0], editVersion = audio[list.start];
      const entryBytes = editVersion === 0 ? 12 : editVersion === 1 ? 20 : 0;
      if (!entryBytes || list.end - list.start !== 8 + entryBytes || audio.readUInt32BE(list.start + 4) !== 1) return null;
      const offset = list.start + 8;
      const segment = editVersion === 0 ? audio.readUInt32BE(offset) : Number(audio.readBigUInt64BE(offset));
      const mediaStart = editVersion === 0 ? audio.readInt32BE(offset + 4) : Number(audio.readBigInt64BE(offset + 8));
      if (!Number.isSafeInteger(segment) || !Number.isSafeInteger(mediaStart) || mediaStart < 0 || audio.readInt32BE(list.end - 4) !== 0x00010000) return null;
      const movie = boxes(moov.start, moov.end).find(b => b.type === "mvhd"); if (!movie) return null;
      const movieVersion = audio[movie.start], movieScaleOffset = movieVersion === 0 ? 12 : movieVersion === 1 ? 20 : -1;
      if (movieScaleOffset < 0 || movie.end - movie.start < movieScaleOffset + 4) return null;
      const movieScale = audio.readUInt32BE(movie.start + movieScaleOffset); if (!movieScale) return null;
      effectiveMs = segment / movieScale * 1000;
      const startMs = mediaStart / scale * 1000;
      if (startMs + effectiveMs > timelineMs + tickMs || timelineMs - effectiveMs > paddingMs + tickMs) return null;
    } else {
      // Some native Apple containers carry gapless priming as iTunSMPB rather than an edit list.
      // Do not trust that free-form tag: accept only the same bounded codec-frame overhead.
      if (timelineMs - declaredMs > paddingMs + tickMs || declaredMs - timelineMs > frameMs + tickMs) return null;
      effectiveMs = Math.min(timelineMs, declaredMs);
    }
    if (effectiveMs < 250 || effectiveMs > 15_000 || Math.abs(effectiveMs - declaredMs) > paddingMs + tickMs) return null;
    const durationMs = Math.round(effectiveMs);
    const stsz = sampleTables.find(b => b.type === "stsz"); if (!stsz || stsz.end - stsz.start < 12 || audio.readUInt32BE(stsz.start + 8) !== sampleCount) return null;
    const fixedSize = audio.readUInt32BE(stsz.start + 4);
    let sampleBytes = fixedSize * sampleCount;
    if (!fixedSize) {
      if (stsz.end - stsz.start !== 12 + sampleCount * 4) return null;
      for (let n = 0; n < sampleCount; n++) sampleBytes += audio.readUInt32BE(stsz.start + 12 + n * 4);
    }
    if (!sampleBytes || sampleBytes > root.filter(b => b.type === "mdat").reduce((sum, b) => sum + b.end - b.start, 0)) return null;
    return { audio, durationMs };
  } catch { return null; }
}
