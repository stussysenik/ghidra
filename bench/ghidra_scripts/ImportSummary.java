//@category Benchmark

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;
import java.util.TreeMap;
import java.util.TreeSet;

import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.address.AddressIterator;
import ghidra.program.model.mem.MemoryBlock;
import ghidra.program.model.symbol.Symbol;
import ghidra.program.model.symbol.SymbolIterator;
import ghidra.program.model.symbol.SymbolTable;
import ghidra.program.model.symbol.SymbolType;

public class ImportSummary extends GhidraScript {

	private static final class SeedRecord {
		private final long entryAddress;
		private String source;
		private String name;

		private SeedRecord(long entryAddress, String source, String name) {
			this.entryAddress = entryAddress;
			this.source = source;
			this.name = name;
		}
	}

	@Override
	public void run() throws Exception {
		String[] args = getScriptArgs();
		if (args.length != 1) {
			throw new IllegalArgumentException("expected one argument: <output-json-path>");
		}

		SymbolTable symbolTable = currentProgram.getSymbolTable();
		TreeMap<Long, SeedRecord> seeds = new TreeMap<>();
		TreeSet<String> imports = new TreeSet<>();

		long entryPoint = 0;
		AddressIterator entryPoints = symbolTable.getExternalEntryPointIterator();
		while (entryPoints.hasNext()) {
			Address address = entryPoints.next();
			long offset = address.getUnsignedOffset();
			entryPoint = entryPoint == 0 ? offset : entryPoint;
			upsertSeed(seeds, offset, "entry_point", bestNameAt(symbolTable, address));
		}

		int symbolCount = 0;
		SymbolIterator symbols = symbolTable.getAllSymbols(true);
		while (symbols.hasNext() && !monitor.isCancelled()) {
			Symbol symbol = symbols.next();
			if (symbol == null) {
				continue;
			}
			symbolCount += 1;

			if (symbol.getSymbolType() == SymbolType.FUNCTION && !symbol.isExternal()) {
				upsertSeed(seeds, symbol.getAddress().getUnsignedOffset(), "function_symbol",
					symbol.getName());
			}
		}

		SymbolIterator externalSymbols = symbolTable.getExternalSymbols();
		while (externalSymbols.hasNext() && !monitor.isCancelled()) {
			Symbol symbol = externalSymbols.next();
			if (symbol == null) {
				continue;
			}
			if (!symbol.getName().isEmpty()) {
				imports.add(symbol.getName());
			}
		}

		MemoryBlock[] blocks = currentProgram.getMemory().getBlocks();
		StringBuilder json = new StringBuilder();
		json.append("{\"schema_version\":1");
		json.append(",\"format\":");
		appendJsonString(json, currentProgram.getExecutableFormat());
		json.append(",\"entry_point\":").append(entryPoint);
		json.append(",\"memory_block_count\":").append(blocks.length);
		json.append(",\"symbol_count\":").append(symbolCount);
		json.append(",\"function_seed_count\":").append(seeds.size());
		json.append(",\"import_count\":").append(imports.size());
		json.append(",\"function_seeds\":[");

		boolean first = true;
		for (SeedRecord seed : seeds.values()) {
			if (!first) {
				json.append(',');
			}
			first = false;
			json.append("{\"entry_address\":").append(seed.entryAddress);
			json.append(",\"source\":");
			appendJsonString(json, seed.source);
			json.append(",\"name\":");
			if (seed.name == null) {
				json.append("null");
			}
			else {
				appendJsonString(json, seed.name);
			}
			json.append('}');
		}

		json.append("],\"imports\":[");
		first = true;
		for (String name : imports) {
			if (!first) {
				json.append(',');
			}
			first = false;
			json.append("{\"name\":");
			appendJsonString(json, name);
			json.append('}');
		}
		json.append("]}");

		Files.writeString(Path.of(args[0]), json.toString() + "\n", StandardCharsets.UTF_8);
	}

	private static void upsertSeed(Map<Long, SeedRecord> seeds, long address, String source,
			String name) {
		SeedRecord existing = seeds.get(address);
		if (existing == null) {
			seeds.put(address, new SeedRecord(address, source, normalizeName(name)));
			return;
		}

		if ("entry_point".equals(source)) {
			existing.source = source;
		}
		if (existing.name == null) {
			existing.name = normalizeName(name);
		}
	}

	private static String bestNameAt(SymbolTable symbolTable, Address address) {
		Symbol[] symbols = symbolTable.getSymbols(address);
		for (Symbol symbol : symbols) {
			if (symbol == null || symbol.getName().isEmpty()) {
				continue;
			}
			if (!symbol.isExternal()) {
				return symbol.getName();
			}
		}
		for (Symbol symbol : symbols) {
			if (symbol != null && !symbol.getName().isEmpty()) {
				return symbol.getName();
			}
		}
		return null;
	}

	private static String normalizeName(String value) {
		if (value == null || value.isEmpty()) {
			return null;
		}
		return value;
	}

	private static void appendJsonString(StringBuilder out, String value) {
		out.append('"');
		for (int i = 0; i < value.length(); i++) {
			char ch = value.charAt(i);
			switch (ch) {
				case '\\':
					out.append("\\\\");
					break;
				case '"':
					out.append("\\\"");
					break;
				case '\n':
					out.append("\\n");
					break;
				case '\r':
					out.append("\\r");
					break;
				case '\t':
					out.append("\\t");
					break;
				default:
					if (ch < 0x20) {
						out.append(String.format("\\u%04x", (int) ch));
					}
					else {
						out.append(ch);
					}
			}
		}
		out.append('"');
	}
}
