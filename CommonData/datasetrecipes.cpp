//
// Copyright (C) 2013-2026 University of Amsterdam
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public
// License along with this program.  If not, see
// <http://www.gnu.org/licenses/>.
//
#include "datasetrecipes.h"
#include "workspace.h"
#include "qutils.h"
#include <stdexcept>

namespace DataSetRecipes
{

std::string qualifiedColumnRef(const std::string & dataSetTitle, const std::string & filterName, const std::string & columnName)
{
	//Built through the shared surface-form grammar, so the desktop scanner and the engine's
	//run-time rewrite parse exactly what we emit.
	QualifiedColumnRef ref;
	ref.dataSetName	= tq(dataSetTitle);
	ref.filterName	= tq(filterName);
	ref.columnName	= tq(columnName);

	return fq(ref.render());
}

std::string rColumnRef(const ColumnRef & ref)
{
	if(ref.dataSetTitle.empty())
		return ref.columnName;	//bare: the run's own slice (encoded at send like any bare name)

	return qualifiedColumnRef(ref.dataSetTitle, ref.filterName, ref.columnName);
}

namespace
{

std::vector<std::string> stringArray(const Json::Value & array)
{
	std::vector<std::string> out;
	if(array.isArray())
		for(const Json::Value & entry : array)
			if(entry.isString() && !entry.asString().empty())
				out.push_back(entry.asString());
	return out;
}

std::vector<ColumnRef> columnRefArray(const Json::Value & array)
{
	std::vector<ColumnRef> out;
	if(!array.isArray())
		return out;

	for(const Json::Value & entry : array)
	{
		if(!entry.isObject())
			continue;

		ColumnRef ref;
		ref.columnName		= entry.get("columnName", "").asString();
		ref.dataSetTitle	= entry.get("dataSetTitle", "").asString();
		ref.filterName		= entry.get("filterName", "").asString();

		if(!ref.columnName.empty())
			out.push_back(ref);
	}

	return out;
}

std::string quoteLiteral(const std::string & text)
{
	//A double-quoted R string literal, escaped R-style.
	std::string out = "\"";
	for(char c : text)
	{
		switch(c)
		{
		case '"':	out += "\\\"";	break;
		case '\\':	out += "\\\\";	break;
		case '\n':	out += "\\n";	break;
		case '\r':	out += "\\r";	break;
		case '\t':	out += "\\t";	break;
		default:	out += c;		break;
		}
	}
	out += "\"";
	return out;
}

std::string cLiteralList(const std::vector<std::string> & literals)
{
	std::string out = "c(";
	for(size_t i = 0; i < literals.size(); i++)
	{
		if(i) out += ", ";
		out += quoteLiteral(literals[i]);
	}
	out += ")";
	return out;
}

//The rename block that applies the user's preview edits: `names(out)[names(out) == "<generated>"] <- "<custom>"`.
std::string renameStatements(const Json::Value & renames)
{
	std::string out;
	if(!renames.isObject())
		return out;

	for(const std::string & generated : renames.getMemberNames())
	{
		const std::string custom = renames.get(generated, "").asString();
		if(custom.empty() || custom == generated)
			continue;

		out += "names(out)[names(out) == " + quoteLiteral(generated) + "] <- " + quoteLiteral(custom) + "\n";
	}

	return out;
}

void require(bool condition, const std::string & message)
{
	if(!condition)
		throw std::runtime_error(message);
}

} // namespace

std::string longToWideRCode(const Json::Value & params)
{
	const std::vector<ColumnRef> idColumns			= columnRefArray(params.get("idColumns", Json::nullValue));
	const std::vector<ColumnRef> conditionColumns	= columnRefArray(params.get("conditionColumns", Json::nullValue));
	const std::vector<ColumnRef> measureColumns		= columnRefArray(params.get("measureColumns", Json::nullValue));

	require(!idColumns.empty(),			"Long to wide needs at least one id column.");
	require(!conditionColumns.empty(),	"Long to wide needs at least one condition column.");
	require(!measureColumns.empty(),	"Long to wide needs at least one measure column.");

	std::vector<std::string> idNames, condNames, measureNames;
	for(const ColumnRef & ref : idColumns)			idNames.push_back(ref.columnName);
	for(const ColumnRef & ref : conditionColumns)	condNames.push_back(ref.columnName);
	for(const ColumnRef & ref : measureColumns)		measureNames.push_back(ref.columnName);

	//The frame is built from the run's own slice (the primary input), so every reference is
	//bare; renaming to literals immediately keeps reshape's string arguments out of the
	//encoded-token namespace.
	std::vector<std::string> allRefs, allNames;
	for(const ColumnRef & ref : idColumns)			{ allRefs.push_back(rColumnRef(ref)); allNames.push_back(ref.columnName); }
	for(const ColumnRef & ref : conditionColumns)	{ allRefs.push_back(rColumnRef(ref)); allNames.push_back(ref.columnName); }
	for(const ColumnRef & ref : measureColumns)		{ allRefs.push_back(rColumnRef(ref)); allNames.push_back(ref.columnName); }

	//One condition column is the timevar itself; several are pasted into a combined one.
	const std::string combinedCondition = ".__condition__";
	const std::string timevar = condNames.size() == 1 ? condNames[0] : combinedCondition;

	std::string code;
	code += "dfr <- data.frame(";
	for(size_t i = 0; i < allRefs.size(); i++)
		code += (i ? ", " : "") + allRefs[i];
	code += ")\n";

	code += "names(dfr) <- " + cLiteralList(allNames) + "\n";

	if(condNames.size() > 1)
	{
		code += "dfr[[" + quoteLiteral(combinedCondition) + "]] <- paste(";
		for(size_t i = 0; i < condNames.size(); i++)
		{
			if(i) code += ", ";
			code += "dfr[[" + quoteLiteral(condNames[i]) + "]]";
		}
		code += ", sep = \"_\")\n";
	}

	std::vector<std::string> reshapedColumns = idNames;
	reshapedColumns.push_back(timevar);
	reshapedColumns.insert(reshapedColumns.end(), measureNames.begin(), measureNames.end());

	code += "out <- reshape(dfr[, " + cLiteralList(reshapedColumns) + "], direction = \"wide\", idvar = " + cLiteralList(idNames)
			+ ", timevar = " + quoteLiteral(timevar) + ", v.names = " + cLiteralList(measureNames) + ")\n";

	code += renameStatements(params.get("renames", Json::nullValue));

	code += "out\n";
	return code;
}

std::string wideToLongRCode(const Json::Value & params)
{
	const std::vector<ColumnRef>	idColumns		= columnRefArray(params.get("idColumns", Json::nullValue));
	const Json::Value &				groupsJson		= params.get("measureGroups", Json::nullValue);
	const std::vector<std::string>	levels			= stringArray(params.get("levels", Json::nullValue));
	const std::string				keyColumnName	= params.get("keyColumnName", "").asString();

	require(!idColumns.empty(),		"Wide to long needs at least one id column.");
	require(groupsJson.isArray() && groupsJson.size() > 0, "Wide to long needs at least one measure group.");
	require(!levels.empty(),		"Wide to long needs the level labels of the measurement occasions.");
	require(!keyColumnName.empty(),	"Wide to long needs a name for the column that holds the levels.");

	//Each group becomes one value column; all groups must span the same levels (the measurement
	//occasions), so `varying` is one flat vector in v.names-major order with shared `times`
	//(the documented reshape form). The id columns ride in the frame (they are `idvar`) but are
	//not `varying`.
	std::vector<std::string> idNames, valueNames, frameRefs, frameNames, varyingNames;
	for(const ColumnRef & ref : idColumns)
	{
		idNames.push_back(ref.columnName);
		frameRefs.push_back(rColumnRef(ref));
		frameNames.push_back(ref.columnName);
	}

	for(Json::ArrayIndex g = 0; g < groupsJson.size(); g++)
	{
		const Json::Value & group = groupsJson[g];
		const std::vector<ColumnRef> measureColumns = columnRefArray(group.get("measureColumns", Json::nullValue));

		require(!measureColumns.empty(),										"Every measure group needs at least one measure column.");
		require(measureColumns.size() == levels.size(),							"Every measure group needs exactly one column per level (" + std::to_string(levels.size()) + "); the groups must share their measurement occasions.");

		const std::string valueName = group.get("valueColumnName", "").asString();
		require(!valueName.empty(),												"Every measure group needs a name for its value column.");

		valueNames.push_back(valueName);
		for(const ColumnRef & ref : measureColumns)
		{
			frameRefs.push_back(rColumnRef(ref));
			frameNames.push_back(ref.columnName);
			varyingNames.push_back(ref.columnName);
		}
	}

	std::string code;
	code += "dfr <- data.frame(";
	for(size_t i = 0; i < frameRefs.size(); i++)
		code += (i ? ", " : "") + frameRefs[i];
	code += ")\n";

	code += "names(dfr) <- " + cLiteralList(frameNames) + "\n";

	code += "out <- reshape(dfr, direction = \"long\", idvar = " + cLiteralList(idNames)
			+ ", varying = " + cLiteralList(varyingNames)
			+ ", v.names = " + cLiteralList(valueNames)
			+ ", times = " + cLiteralList(levels)
			+ ", timevar = " + quoteLiteral(keyColumnName) + ")\n";

	code += "out\n";
	return code;
}

std::string mergeRCode(const Json::Value & params)
{
	const Json::Value & inputsJson = params.get("inputs", Json::nullValue);
	const Json::Value & joinsJson = params.get("joins", Json::nullValue);

	require(inputsJson.isArray() && inputsJson.size() >= 2, "Merging needs at least two input datasets.");
	require(joinsJson.isArray() && joinsJson.size() == inputsJson.size() - 1, "Every extra input needs a join.");

	//Input 0 is the run's primary input: its columns are bare (the run's own slice). Every
	//further input is a foreign slice: qualified surface forms, so the sidecar scan stamps
	//their filter ids and the engine loads the slices.
	std::vector<std::string> primaryKeyNames;

	std::string code;
	std::vector<std::string> frameNames;

	for(Json::ArrayIndex i = 0; i < inputsJson.size(); i++)
	{
		const Json::Value & input = inputsJson[i];
		const std::vector<ColumnRef> keyColumns		= columnRefArray(input.get("keyColumns", Json::nullValue));
		const std::vector<ColumnRef> otherColumns	= columnRefArray(input.get("columns", Json::nullValue));

		require(!keyColumns.empty(), "Every input needs at least one key column.");

		if(i == 0)
			for(const ColumnRef & ref : keyColumns)
				primaryKeyNames.push_back(ref.columnName);

		//Every input's key columns are renamed to the primary input's key names (positionally),
		//so all merge steps share one literal `by`.
		std::vector<std::string> refs, names;
		for(size_t k = 0; k < keyColumns.size(); k++)
		{
			refs.push_back(rColumnRef(keyColumns[k]));
			names.push_back(k < primaryKeyNames.size() ? primaryKeyNames[k] : keyColumns[k].columnName);
		}
		for(const ColumnRef & ref : otherColumns)
		{
			refs.push_back(rColumnRef(ref));
			names.push_back(ref.columnName);
		}

		const std::string frameName = "in" + std::to_string(i + 1);
		frameNames.push_back(frameName);

		code += frameName + " <- data.frame(";
		for(size_t r = 0; r < refs.size(); r++)
			code += (r ? ", " : "") + refs[r];
		code += ")\n";

		code += "names(" + frameName + ") <- " + cLiteralList(names) + "\n";
	}

	const std::string firstKeyLiteralList = [&]()
	{
		std::vector<std::string> literals;
		for(const std::string & key : primaryKeyNames)
			literals.push_back(key);
		return cLiteralList(literals);
	}();

	auto allFlags = [](const std::string & join) -> std::pair<bool, bool>
	{
		if(join == "left")	return { true,	false	};
		if(join == "right")	return { false,	true	};
		if(join == "full")	return { true,	true	};
		return { false, false };	//inner
	};

	for(Json::ArrayIndex j = 0; j < joinsJson.size(); j++)
	{
		const std::string join = joinsJson[j].get("type", "inner").asString();
		const auto [allX, allY] = allFlags(join);

		const std::string target = j == 0 ? frameNames[0] : "out";

		//`by` is positional: the name collides with base R's by() function, and assigning to a
		//whitelisted function name is exactly what the whitelist scan refuses.
		code += "out <- merge(" + target + ", " + frameNames[j + 1] + ", " + firstKeyLiteralList
				+ ", all.x = " + (allX ? "TRUE" : "FALSE")
				+ ", all.y = " + (allY ? "TRUE" : "FALSE") + ")\n";
	}

	code += "out\n";
	return code;
}

} // namespace DataSetRecipes
