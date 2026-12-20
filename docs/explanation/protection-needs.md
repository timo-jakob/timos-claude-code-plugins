# Protection needs

How bad would it be if a product's information leaked, was falsified, was unavailable or was lost? The answer is the
product's **protection needs**: one level per class of protection. It is what justifies effort later, such as how much
isolation, how much redundancy and how often a backup, and it has to be known before a Feature is built, not
discovered on a finished diff. This page explains how the family reaches that answer and why it works this way.

Two documents hold it. The owner's **protection scheme** is the scale: the classes, the levels and what each level
means ([Declare a protection scheme](../how-to/declare-a-protection-scheme.md)). The **assessment** rates one product
on that scale ([Assess a product's protection needs](../how-to/assess-a-products-protection-needs.md)). Their fields
and rules are on [Protection contracts](../reference/protection-contracts.md). The examples here are an invented
table-booking product, Tablebook, on an invented scale of Routine, Serious and Severe.

## The scale is the owner's

A scale carries amounts of money and tolerable durations, which are company policy. The family therefore ships none,
names no level of its own and assumes no number of levels or classes: every tool reads them from the scheme. Without
a scheme nothing here is active. A built-in default would look like a policy decision nobody took.

Every damage amount falls into exactly one level, because a level states only its upper bound. A scale with a hole
in it lets two people rate the same damage differently, and neither of them is wrong.

## Why the whole product is rated

The business feels an outage or a leak of the *product*. Nobody can say how bad it is that the web app is down
without knowing what the product does while it is down. Rating the parts separately also produces ratings that do not
add up: each part looks harmless on its own, and nobody has said what losing them together means, or one part is rated
higher than anything it serves.

So there is one assessment per product, kept with its charter, and no component, repository or Feature carries a
rating of its own. A Feature is defined against the product's rating, and a component is described by what it does to
that rating.

## How kinds of information lead to the rating

The product is rated through what it holds. Each **kind of information** gets a level in every class, with one
sentence saying what would happen:

| Kind | Secrecy | Uptime |
| --- | --- | --- |
| Guest contact details | Serious: a leaked guest list reaches the press | Routine: staff call guests back later |
| Booking calendar | Routine: a competitor sees how full the tables are | Serious: guests are turned away for a day |

**The highest level wins.** A product is as sensitive as the most sensitive thing it holds, so Tablebook starts at
Serious in both classes. The rule keeps a rating traceable: whoever doubts it can follow it to a kind and to the
sentence beside it.

Two deviations are allowed, each only with a written reason:

- **Raised**, when many harmless records together are not harmless. Losing one guest's details is Serious.
  Losing every guest of the group in one breach is worse, so Tablebook's Secrecy is raised to Severe.
- **Lowered**, when no single place holds enough to matter. That argument is easily stretched, so it may lower the
  rating by one level at most.

A kind the assessment does not know has no level, so nobody has decided how bad its loss would be. That is why a
Feature that brings a new kind stops until someone has.

## What a contribution is

Each component states what it **contributes** to the product's need, in answer to one question that is the same in
every class: *if this component alone failed or was compromised, what happens to the product's need?*

- **It breaks.** The need is no longer met. Tablebook's booking API holds every guest's details, so compromising it
  exposes them all.
- **It degrades.** The product is worse, but the need holds. Without the web app, guests book by phone.
- **None.** It does not matter.

A contribution is not a small rating. It says nothing about the component by itself, only about the product without
it. It also checks the rating: when a class is rated above the lowest level and no component breaks it, either the
rating is too high or a component is described too kindly.

The contribution is what makes the rating useful in daily work. A story that changes the booking API inherits the
product's full level as a requirement. One that changes only the web app has to not make things worse. That is also
why a story that would change a contribution stops: it would alter the ground the requirement stands on.

## Why a decided target is checked against its level

An owner often decides a concrete value, such as "back within twelve hours", long before or after the rating. The
two answer the same question, so they can contradict each other: a level that tolerates a day beside a commitment of
three says that three days are acceptable and that they are not.

The level is what the damage justifies, so the target must be at least as strict. A stricter target is fine, since an
owner may promise more than the damage demands. A weaker one is an error the validator reports, and a human settles
it: either the target is tightened, or the rating was too high.

## Who decides, and when it is decided again

The agent reads the evidence, proposes levels and challenges what looks too low. It never decides one. A level is a
statement about what the business can bear, and that judgement cannot be read from a data model.

The assessment is judged against the scheme as it is now. When the scheme changes, the old rating may still follow
every rule while its words mean something else. It is called **stale** rather than wrong, and a human re-confirms it.

## What it does not do

It says how much protection is needed, not what threatens the product or which measures answer that. It does not map a
level to a technical measure, does not weigh review findings, and sets no monitoring targets.
