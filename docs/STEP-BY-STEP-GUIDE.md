# Step by step: first install

Do the **main node first** (it only starts sharing its list; its list is not changed).
Then one other node, check it, then the rest, one at a time.

## 1. On the main node (for example 684972)

Log in with SSH and paste the quick install line from the [README](../README.md).
Answer with the main node's own number for **both** questions (this node, and the main node).
It says *This is the main node*.

## 2. On the first other node (for example 684973)

Paste the same line. Type this node's number, then press Enter for the main node (684972).

The look-only check shows the main node it found, and any favorites that are only on this
node. If you want to keep those here, type **y** when the installer asks.

## 3. Check it

```
sudo favorites-sync --status
```

*Last run* should say *Copied main node 684972's list* or *Already matches*.
Reload AllScan or StumpyWare on that node: the list should match the main node's.

## 4. Try a change

Add a favorite on the **main node** in AllScan or StumpyWare. On the other node, run:

```
sudo favorites-sync
```

Reload its page. The new favorite is there. (Without this, it shows up within 15 minutes.)

## 5. The rest of the nodes

Same as step 2, one node at a time.
