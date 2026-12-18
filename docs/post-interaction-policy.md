# Post interaction policy

PostInteractionPolicy is a deterministic Flutter-side helper for presenting post interaction state.

It may normalize server-provided reaction counts, selected reaction state and available interaction affordances. It must not create canonical interaction records, infer authorization, or mutate social state locally.

All likes, reactions, comments, saves, blocks and moderation decisions are submitted to Main. The client updates its presentation from Main responses and reconciles optimistic state after failures.
