// Node stand-in for "cloudflare:workers" so the Durable Object class runs in plain vitest.
export class DurableObject {
  constructor(
    protected ctx: any,
    protected env: any,
  ) {}
}
