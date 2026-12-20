# Declare a protection scheme

A protection scheme is your scale for how much protection a product needs: the classes you judge, the levels you
use, and what each level means in damage and in time. You write it once, beside your written policy, and every
product assessed against it uses the same one. The family ships no scale: the amounts and durations are your policy,
so only you can set them. Why a product is rated at all is
[Protection needs](../explanation/protection-needs.md).

You need:

- your written policy, or the people who can decide what one says;
- the `product` plugin ([Install and use the plugins](install-and-use-plugins.md)), plus `yq` and `jq`
  (`brew install yq jq`).

Everything below is invented: Tablebook, a table-booking product, and its scale are made up for this page. Copy the
shape, never the numbers.

## Decide where it lives

The file is always `docs/product/protection-scheme.yaml`. Put it in one of two places:

- **in the product's own repository**, when the scale serves one product;
- **in a docs or policy repository your product repositories link as a submodule**, when several products share it
  ([Link your reference documents](link-your-reference-documents.md)).

The repository itself is searched first, then each submodule in the order `.gitmodules` declares them. The first one
that holds the file wins, so a product with its own file does not use the shared one.

## Write the file

This scheme has three levels and two classes. Use as many of either as your policy has, with your own names:

```yaml
schema: protection-scheme/v1
currency: EUR
levels:
  - { id: L1, name: Routine }
  - { id: L2, name: Serious }
  - { id: L3, name: Severe }
classes:
  - id: secrecy
    name: Secrecy
    guide: none
    guide_label: null
    levels:
      L1: { criteria: Disclosure embarrasses a team., damage_up_to: 10000, tolerates: null }
      L2: { criteria: Disclosure reaches customers., damage_up_to: 250000, tolerates: null }
      L3: { criteria: Disclosure ends a customer relationship., damage_up_to: null, tolerates: null }
  - id: uptime
    name: Uptime
    guide: duration
    guide_label: Tolerable outage
    levels:
      L1: { criteria: Staff work around it on paper., damage_up_to: 10000, tolerates: P1W }
      L2: { criteria: Orders are a day late., damage_up_to: 250000, tolerates: P1D }
      L3: { criteria: Orders are lost., damage_up_to: null, tolerates: PT4H }
```

1. **List the levels, lowest first.** The order is the scale. Ids are yours to choose, and permanent: once an
   assessment uses a level or a class, never rename its id.
2. **Add one class per kind of harm you judge.** Set `guide: duration` when the class is also measured in time, such
   as a tolerable outage, and name that time in `guide_label`. Set `guide: none` otherwise.
3. **Give every class an entry for every level**: the `criteria` as a sentence people can match a case against, and
   `damage_up_to`, the highest damage that still belongs to the level. The top level has no upper bound, so its
   `damage_up_to` is `null`. A class you judge by its criteria alone has `null` on every level.
4. **In a `duration` class, set `tolerates`** to the longest time the level still accepts, shorter with each level.
   Write it in weeks, days, hours and minutes: `P2W`, `P1DT12H`, `PT15M`. A month has no fixed length, so `P1M` is
   rejected; write `P30D` when that is what you mean.

Every field and rule is on [Protection contracts](../reference/protection-contracts.md).

## Close the gaps your policy leaves

A written policy often leaves amounts that belong to no level. Suppose Tablebook's policy says:

| Level | Damage, as the policy words it |
| --- | --- |
| Routine | up to 10,000 EUR |
| Serious | from 50,000 EUR to 250,000 EUR |
| Severe | more than 250,000 EUR |

A damage of 30,000 EUR is in no level, so two people would rate it differently. The scheme cannot express that gap:
a level holds only its upper bound, and the next level starts where it ends. Decide which of the two levels the gap
belongs to:

- **The level above takes it.** Keep Routine at `damage_up_to: 10000`. Everything over 10,000 EUR is now Serious.
  This is the stricter choice, and what the example file does.
- **The level below takes it.** Set Routine to `damage_up_to: 50000`. Everything up to 50,000 EUR is now Routine.

A value exactly on a boundary belongs to the lower level: with Routine at `damage_up_to: 10000`, a damage of
10,000 EUR is Routine. The same decision settles an overlap, where the policy puts one amount into two levels: the
lower level's bound is the boundary, and the level above starts after it.

For a time, a policy often gives a range, such as "an outage of one to three days". `tolerates` takes one value, the
longest the level still accepts.

Then change the written policy to say the same. The two are read by different people, and they must not disagree.

## Check it

From the repository that holds the file (`<product plugin>` is the plugin's install directory):

```bash
<product plugin>/scripts/validate-protection-scheme.zsh docs/product/protection-scheme.yaml
```

It prints `protection-scheme: valid`, or one line per violation, all of them at once. Were Serious bounded at
10,000 EUR like Routine, it would say:

```text
protection-scheme: damage-not-increasing: class secrecy: level L2 (Serious) bound 10000 is not above level L1 (Routine) bound 10000
```

[The rules](../reference/protection-contracts.md#the-schemes-rules) say what each name means.

## Commit it, and what starts then

Commit the file through a pull request, reviewed by whoever owns the policy. From then on the checks are active in
every repository that finds the scheme:

- `/product:define-feature` defines a Feature only against a current assessment, so write that once this pull
  request is merged, in a pull request of its own:
  [Assess a product's protection needs](assess-a-products-protection-needs.md);
- `/development:refine-issue` checks which components a Feature's stories change, but only for a Feature whose
  merged definition names kinds of information. A Feature defined before the scheme existed is not checked until
  `/product:define-feature <N>` is run on it again and the new definition is merged.

A repository that finds no scheme behaves exactly as before.

## Change it later

Any committed change to the file, a reworded criterion included, makes every assessment made against it **stale**,
because the meaning of a level may have changed. Each product's owner then re-confirms the rating:
[After the scheme changes](assess-a-products-protection-needs.md#after-the-scheme-changes). So change the scheme
deliberately, and collect small corrections into one change.
