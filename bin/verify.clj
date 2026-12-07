;; Driven by bin/verify. transit.verify only runs the implementations it
;; knows and never fails the process, so call its per-encoding entry point
;; directly, print its report, and exit non-zero on any failed roundtrip.
(require 'transit.verify '[transit.generators :as gen])

(defn failures [results]
  (if (nil? results)
    1 ; the run itself threw; transit.verify already printed the trace
    (->> (:tests results)
         (remove #(= :time (:test-name %)))
         (mapcat :result)
         (remove #(= :success (:status %)))
         count)))

(let [n 300
      forms (doall (take n (repeatedly gen/ednable)))
      total (reduce
             (fn [acc enc]
               (println (format "testing transit-swift's %s encoding skills..." (name enc)))
               (let [results (transit.verify/verify-impl-encoding
                              "../transit-swift/bin/roundtrip" enc
                              {:gen n :generated-forms forms})]
                 (when results
                   (transit.verify/report (assoc results :project "transit-swift")))
                 (+ acc (failures results))))
             0
             [:json :json-verbose :msgpack])]
  (shutdown-agents)
  (if (zero? total)
    (println "All roundtrips passed.")
    (do (println (str total " roundtrip failure(s).")) (System/exit 1))))
