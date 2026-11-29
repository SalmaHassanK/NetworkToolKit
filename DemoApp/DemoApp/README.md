# NetworkToolKit demo app

Shows what the inspector records for common networking situations.

## Run it

1. Open `DemoApp.xcodeproj` (this folder).
2. Select the `DemoApp` scheme and an iOS Simulator.
3. Run.

The project uses the package from this repository, so library changes show up on the next build. To run on a device, choose your own team and bundle identifier under *Signing & Capabilities*.

## Network modes

By default every request is answered locally by `DemoStubProtocol`, so results are the same on any network, including offline. Turn on **Use live network** to call `jsonplaceholder.typicode.com` and `httpbin.org` instead. Those are third-party test services and can be slow, rate limited or blocked.

## Scenarios

| Scenario | What it shows |
| --- | --- |
| GET / POST / DELETE a Post | One request per chain |
| Primary → Fallback | A 404 followed by a second call in the same chain |
| Parallel Burst | Four independent chains at once |
| Sequential Chain | Three dependent requests sharing one correlation ID |
| 404 Not Found / 500 Server Error | Client and server errors |
| Slow Response | A 2-second response |
| Request Timeout | A request that gives up after 3 seconds |

Tap the round button to open the inspector, and use its share button to export the logs.
