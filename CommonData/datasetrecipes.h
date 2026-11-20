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
#ifndef DATASETRECIPES_H
#define DATASETRECIPES_H

#include <json/json.h>
#include <string>

/// The dataset recipes (computedDataSetType::longToWide / wideToLong / merge): each turns its
/// parameters - stored in the dataset's constructorJson as {"recipe": ..., "params": {...}} -
/// into the R code a computed-dataset run evaluates.
///
/// All generators emit BASE R only (reshape / merge / paste / data.frame / names / c): tidyr and
/// dplyr live in module libraries, which are only on the engine's search path while their module
/// is loaded - recipe code must always run. The encoding discipline: column references are emitted
/// bare (the run's own slice = the primary input) or as qualified surface forms (foreign slices -
/// the sidecar scan stamps those filter ids); every constructed frame is renamed to literal names
/// immediately, so all downstream string arguments (reshape's idvar/varying, merge's by) never
/// touch the encoded-token namespace.
namespace DataSetRecipes
{
	struct ColumnRef
	{
		std::string	columnName;
		std::string	dataSetTitle;	///< "" = bare (the run's own slice); otherwise the qualified surface form
		std::string	filterName;		///< only meaningful with a stamp; "" = that dataset's default filter
	};

	///< A bare column name, or the full qualified surface form "DS"."Filter"."Column"("Type")
	///< for a stamped reference. The bare/qualified split decides which slices the run loads.
	std::string	rColumnRef(const ColumnRef & ref);

	///< The "DS"."Filter"."Column" surface form of a column of some OTHER dataset: how a pane
	///< stores a foreign column in its params.
	std::string	qualifiedColumnRef(const std::string & dataSetTitle, const std::string & filterName, const std::string & columnName);

	///< Throws std::runtime_error with a ready-to-show message when the params are incomplete.
	std::string	longToWideRCode(const Json::Value & params);
	std::string	wideToLongRCode(const Json::Value & params);
	std::string	mergeRCode(const Json::Value & params);
}

#endif // DATASETRECIPES_H
