# Federated feed policy

Flutter renders federated posts as Main-authorized public content. Main remains responsible for local identity, visibility, blocks, moderation, media ownership and interaction authorization. The Federation repository supplies protocol behavior; it is not a product API runtime.

The client uses the same Main feed and interaction contracts for local and remote content. It does not store protocol keys, call remote inbox/outbox endpoints directly, or treat a remote activity as an authorization grant.
