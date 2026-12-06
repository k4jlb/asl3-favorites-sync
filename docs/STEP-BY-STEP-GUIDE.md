# Step by step: first install

**Order:** first your **main node** (the node you use all the time and keep your favorites
on; it becomes the master list). Then the other nodes, one at a time, each pointed at that
main node. Installing on the main node does not change its favorites; it only starts sharing them.

## 1. On the main node (for example 684972)

Log in with SSH and paste the quick install line from the [README](../README.md).
Answer with the main node's own number for **both** questions (this node, and the main node).
It says *This is the main node*.

## 2. On the first other node (for example 684973)

Paste the same line. Type this node's number, then press Enter for the main node (684972).
For how often, press Enter (every hour) or type 2 (every 24 hours).

The look-only check shows the main node it found, and any favorites that are only on this
node. If you want to keep those here, type **y** when the installer asks.

## 3. Check it

```
sudo favorites-sync --status
```

*Last run* should say *Copied main node 684972's list* or *Already matches*.
Reload AllScan or StumpyWare on that node: the list should match the main node's.

## 4. Try a change (both ways)

Add a favorite on **684973** in AllScan or StumpyWare. Then run this on 684973:

```
sudo favorites-sync --now
```

Then on the **main node**:

```
sudo favorites-sync --now
```

Reload the main node's page: the new favorite is there. (Without these commands, it gets
there by itself within an hour or two.) Delete it on the main node the same way, and it
goes away on 684973 too.

## 5. The rest of the nodes

Same as step 2, one node at a time.
