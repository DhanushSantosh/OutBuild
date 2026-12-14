# D3 · Mac review studies

The owner accepted the [D2 navigation proposal](../macos-interaction-plan.md). These three SwiftUI compositions test the same question about Team join recovery. Run `./run.sh` on Apple silicon with macOS 26+ and a matching Swift SDK. Use the rightmost layout menu to switch. Start with Team join recovery, read the report and simulate asking Claude to clarify the read-only folder case.

| Study | What stays visible | Cost |
| --- | --- | --- |
| [Inbox](inbox.png) | Adjacent requests while reading one | Discussion history is out of view |
| [Discussion](discussion.png) | Conversation and latest report, with a reply control at the bottom | Switching requests takes another step |
| [Evidence](evidence.png) | A large document beside its review request | Less context about earlier decisions |

Recommend Discussion for active reviews, with Inbox for triage and Evidence as an expanded reading mode. At [900 points](compact.png) the report opens inline. Compare how quickly you can identify the remaining check, who asked for it and what your response will do.

Static captures use an opaque sidebar and simplified controls in place of live system compositing. Only the sample review is developed in depth. Other destinations are navigation sketches. Search filters sample requests. Messages stay in memory and disappear on exit. No CLI, network or project data access. Decision pending before D4.
