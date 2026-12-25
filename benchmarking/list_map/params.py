"""Parameters shared by gen.py and analyze.py (the repetition counts live here only)."""

# length tag -> (elements, repetitions of the mapping in the base-size `fast` and `map` programs)
LENGTHS = {'1k': (1000, 10000), '100k': (100000, 100), '1m': (1000000, 10)}

# Multipliers on those repetition counts for the long programs, per element type. Nothing is reclaimed
# inside a program, so memory is the limit: about 16.7 bytes per int64/float64 element-mapping, about 8.5
# for int32, 4.5 for int16, 2.5 for int8 (measured, fast_map and map alike). The factors keep the largest
# program (1,000,000 elements) under about 3.5 GB of resident memory.
#   maplong:  map   at 15 / 20 / 30 / 40  x 1e7 element-mappings (1.5e8 .. 4e8): about 1 to 2 s each
#   fastlong: fast_map at 18 / 40 / 70 / 150 x 1e7 (1.8e8 .. 1.5e9): memory-limited, about 0.4 to 0.6 s each
MAP_FACTOR = {'int64': 15, 'float64': 15, 'int32': 20, 'int16': 30, 'int8': 40}
FAST_FACTOR = {'int64': 18, 'float64': 18, 'int32': 40, 'int16': 70, 'int8': 150}

# Number of timed runs per program unless ROUNDS says otherwise.
DEFAULT_ROUNDS = 11


def repetitions(t, tag, mode):
    """How many times the mapping is applied in the program of this mode."""
    reps = LENGTHS[tag][1]
    if mode == 'maplong':
        return reps * MAP_FACTOR[t]
    if mode == 'fastlong':
        return reps * FAST_FACTOR[t]
    return reps
