import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { handle } from "./handler.ts";

// Supabase provides this at run time. It keeps the function alive after the answer is sent.
declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void };

Deno.serve((request) => handle(request, (work) => EdgeRuntime.waitUntil(work)));
