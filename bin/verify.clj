;; Driven by bin/verify. transit.verify only runs the implementations it
;; knows, so call its per-implementation entry point directly.
(require 'transit.verify '[transit.generators :as gen])
(let [n 300
      forms (doall (take n (repeatedly gen/ednable)))]
  (doseq [enc [:json :json-verbose :msgpack]]
    (#'transit.verify/run-test "transit-swift" enc {:gen n :generated-forms forms})))
(shutdown-agents)
