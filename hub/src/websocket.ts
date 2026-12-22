import { createHash } from 'node:crypto';
import { TextDecoder } from 'node:util';
import type { IncomingMessage } from 'node:http';
import type { Duplex } from 'node:stream';

const maxFrameSize = 65_536;
const maxBacklog = 4 * 1024 * 1024;
const utf8 = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

export class WebSocketPeer {
  private readonly socket: Duplex;
  private readonly onMessage: (text: string) => void;
  private pending = Buffer.alloc(0);
  private fragments: Buffer[] = [];
  private messageSize = 0;
  private fragmented = false;
  private closing = false;

  constructor(socket: Duplex, onMessage: (message: string) => void, onClose: () => void) {
    this.socket = socket;
    this.onMessage = onMessage;
    socket.on('error', () => socket.destroy());
    socket.on('close', onClose);
    socket.on('end', () => socket.end());
    socket.on('data', (chunk: Buffer) => this.receive(chunk));
  }

  private frame(opcode: number, payload: Buffer): void {
    if (this.socket.destroyed) return;
    if (this.socket.writableLength + payload.length > maxBacklog) {
      this.closing = true;
      this.socket.destroy();
      return;
    }
    const size = payload.length;
    const header = Buffer.alloc(size < 126 ? 2 : size <= 65_535 ? 4 : 10);
    header[0] = 0x80 | opcode;
    if (size < 126) header[1] = size;
    else if (size <= 65_535) {
      header[1] = 126;
      header.writeUInt16BE(size, 2);
    } else {
      header[1] = 127;
      header.writeBigUInt64BE(BigInt(size), 2);
    }
    this.socket.write(Buffer.concat([header, payload]));
  }

  send(value: unknown): void {
    if (!this.closing) this.frame(1, Buffer.from(JSON.stringify(value)));
  }

  close(code = 1001): void {
    const payload = Buffer.alloc(2);
    payload.writeUInt16BE(code);
    this.finish(payload);
  }

  private finish(payload: Buffer): void {
    if (this.closing) return;
    this.closing = true;
    this.frame(8, payload);
    this.socket.end();
  }

  receive(chunk: Buffer): void {
    if (this.closing) return;
    this.pending = Buffer.concat([this.pending, chunk]);
    while (this.pending.length >= 2 && !this.closing) {
      const first = this.pending[0];
      const second = this.pending[1];
      const final = Boolean(first & 0x80);
      const opcode = first & 0x0f;
      let length = second & 0x7f;
      let offset = 2;
      if ((first & 0x70) || !(second & 0x80) || ![0, 1, 2, 8, 9, 10].includes(opcode) ||
        (opcode >= 8 && (!final || length > 125))) { this.close(1002); return; }
      if (length === 126) {
        if (this.pending.length < 4) return;
        length = this.pending.readUInt16BE(2);
        offset = 4;
        if (length < 126) { this.close(1002); return; }
      } else if (length === 127) {
        if (this.pending.length < 10) return;
        const extendedLength = this.pending.readBigUInt64BE(2);
        if (extendedLength < 65_536n || (extendedLength >> 63n)) { this.close(1002); return; }
        if (extendedLength > BigInt(maxFrameSize)) { this.close(1009); return; }
        length = Number(extendedLength);
        offset = 10;
      }
      if (opcode < 8 && this.messageSize + length > maxFrameSize) { this.close(1009); return; }
      if (this.pending.length < offset + 4 + length) return;
      const mask = this.pending.subarray(offset, offset + 4);
      const payload = this.pending.subarray(offset + 4, offset + 4 + length);
      for (let index = 0; index < length; index += 1) payload[index] ^= mask[index % 4];
      this.pending = this.pending.subarray(offset + 4 + length);
      this.handle(opcode, final, payload);
    }
  }

  private handle(opcode: number, final: boolean, payload: Buffer): void {
    if (opcode === 8) {
      if (payload.length === 1) { this.close(1002); return; }
      if (payload.length >= 2) {
        const code = payload.readUInt16BE();
        if (!((code >= 1000 && code <= 1014 && ![1004, 1005, 1006].includes(code)) || (code >= 3000 && code <= 4999))) {
          this.close(1002);
          return;
        }
        try { utf8.decode(payload.subarray(2)); } catch { this.close(1007); return; }
      }
      this.finish(payload);
      return;
    }
    if (opcode === 9) { this.frame(10, payload); return; }
    if (opcode === 10) return;
    if (opcode === 2) { this.close(1003); return; }
    if ((opcode === 0) !== this.fragmented) { this.close(1002); return; }
    this.fragments.push(payload);
    this.messageSize += payload.length;
    this.fragmented = !final;
    if (!final) return;
    const bytes = Buffer.concat(this.fragments, this.messageSize);
    this.fragments = [];
    this.messageSize = 0;
    let message: string;
    try { message = utf8.decode(bytes); } catch { this.close(1007); return; }
    this.onMessage(message);
  }
}

export function upgradeWebSocket(request: IncomingMessage, socket: Duplex, protocol?: 'alena.v1'): boolean {
  const key = request.headers['sec-websocket-key'];
  const connection = request.headers.connection?.split(',').some((value) => value.trim().toLowerCase() === 'upgrade');
  if (request.method !== 'GET' || request.headers.upgrade?.toLowerCase() !== 'websocket' || !connection ||
    typeof key !== 'string' || !/^[A-Za-z0-9+/]{22}==$/.test(key) || Buffer.from(key, 'base64').toString('base64') !== key) {
    socket.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
    return false;
  }
  if (request.headers['sec-websocket-version'] !== '13') {
    socket.end('HTTP/1.1 426 Upgrade Required\r\nSec-WebSocket-Version: 13\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
    return false;
  }
  const accept = createHash('sha1').update(`${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest('base64');
  socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n' +
    `Sec-WebSocket-Accept: ${accept}\r\n` +
    (protocol ? `Sec-WebSocket-Protocol: ${protocol}\r\n` : '') + '\r\n');
  return true;
}
