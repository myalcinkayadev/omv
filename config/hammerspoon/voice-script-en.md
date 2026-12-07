# Reading for your voice

Read each line as you would teach it: calm, clear, at your own pace. Press Ctrl+Option+N for the next line. A take for each section is plenty.

## Part one

Good morning, and welcome to this lesson.
Today we look at how a system grows from one server to many.
Every design is a trade between what we need now and what we may need later.
A cache keeps answers close, so we don't ask the database twice.
But a cache can be wrong, and stale data is a bug that hides well.
Why does that matter? Because users trust what they see.

## Part two

Let's draw the request as it travels: from the browser, to the load balancer, to a service.
The service checks its cache first. If the answer is there, it returns at once.
If not, it asks the database, stores the answer, and then replies.
Numbers help: one millisecond from memory, ten from the network, a hundred from a slow disk.
Is that fast enough? It depends on what the user is waiting for.

## Part three

Queues smooth out bursts of work. They also make failures quieter, and that can be dangerous.
Ask yourself three questions. What happens when it's slow? What happens when it's down? Who notices first?
Monoliths are not wrong. Microservices are not right. Each fits a team and a moment.
Write down the decision, the options you rejected, and why.
That's all for now. Thank you for watching, and see you in the next lesson.
